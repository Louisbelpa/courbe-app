import BackgroundTasks
import Foundation
import UIKit
import SwiftData

/// Gère le rafraîchissement du solde en arrière-plan pour mettre à jour les notifications 9h/19h.
final class BackgroundBalanceRefreshManager: NSObject {

    static let taskIdentifier = "com.perso.BanquePerso.refreshBalance"
    static let shared = BackgroundBalanceRefreshManager()

    override init() {
        super.init()
    }

    /// À appeler au lancement de l'app : enregistre le handler de la tâche.
    func registerTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleRefreshBalance(task: refreshTask)
        }
    }

    /// Planifie la prochaine exécution en arrière-plan (à appeler quand l'app passe en arrière-plan ou au premier plan).
    func scheduleNextRefresh() {
        let morning = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
        let evening = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)
        guard morning || evening else { return }
        // Vérifier si au moins un profil a une session Enable Banking
        let anyProfileHasSession = ProfileStore.shared.profiles.contains { profile in
            KeychainHelper.loadEBSessionId(profileId: profile.id.uuidString) != nil
        }
        guard anyProfileHasSession else { return }

        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        // Prochaine exécution : 30 min avant la prochaine 9h ou 19h
        request.earliestBeginDate = nextNotificationRefreshDate()
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            AppLogger.network.error("BGTask submit error: \(error.localizedDescription)")
        }
    }

    /// Date la plus proche parmi (prochaine notification - 30 min),
    /// pour exécuter avant la notification (fenêtres configurées).
    private func nextNotificationRefreshDate() -> Date? {
        let cal = Calendar.current
        let now = Date()
        let morningEnabled = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
        let eveningEnabled = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)

        var candidates: [Date] = []
        func addCandidate(enabled: Bool, hour: Int, minute: Int) {
            guard enabled else { return }
            var comps = cal.dateComponents([.year, .month, .day], from: now)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            guard let notifToday = cal.date(from: comps) else { return }
            let notif = notifToday > now ? notifToday : (cal.date(byAdding: .day, value: 1, to: notifToday) ?? notifToday)
            let start = notif.addingTimeInterval(-30 * 60)
            candidates.append(start <= now ? now.addingTimeInterval(60) : start)
        }

        addCandidate(enabled: morningEnabled, hour: NotificationScheduler.configuredMorningHour(), minute: NotificationScheduler.configuredMorningMinute())
        addCandidate(enabled: eveningEnabled, hour: NotificationScheduler.configuredEveningHour(), minute: NotificationScheduler.configuredEveningMinute())

        return candidates.min(by: { $0 < $1 })
    }

    private func handleRefreshBalance(task: BGAppRefreshTask) {
        scheduleNextRefresh()

        let lock = NSLock()
        var didComplete = false
        func complete(_ success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !didComplete else { return }
            didComplete = true
            task.setTaskCompleted(success: success)
        }

        task.expirationHandler = {
            complete(false)
        }

        Task {
            let balances = await NotificationScheduler.refreshAllProfileBalances()

            let morning = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
            let evening = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)
            if !balances.isEmpty {
                if morning { NotificationScheduler.scheduleBalanceMorning(balances: balances) }
                if evening { NotificationScheduler.scheduleBalanceEvening(balances: balances) }
            }

            complete(true)
        }
    }
}

// MARK: - Background transactions sync (auto)

/// Planifie un refresh "transactions" en arrière-plan (import incrémental Enable Banking),
/// aux fenêtres 9h / 19h déjà gérées via `NotificationScheduler` (mêmes toggles).
final class BackgroundTransactionSyncManager: NSObject {
    static let taskIdentifier = "com.perso.BanquePerso.refreshTransactions"
    static let shared = BackgroundTransactionSyncManager()

    /// Fourni par le ProfileManager au démarrage pour réutiliser les containers déjà ouverts.
    /// Deux ModelContainer sur le même fichier SQLite ne sont pas supportés par SwiftData et
    /// peuvent déclencher la quarantaine du store (déplacement vers crash-backups/) → données
    /// perdues au prochain lancement. Nil seulement en cold-start BGTask (app tuée).
    nonisolated(unsafe) var containerProvider: ((UserProfile) -> ModelContainer)?

    override init() {
        super.init()
    }

    func registerTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleRefreshTransactions(task: refreshTask)
        }
    }

    func scheduleNextSync() {
        // Éviter de planifier si aucun profil n'est connecté à Enable Banking.
        let anyProfileHasEBSession = ProfileStore.shared.profiles.contains { profile in
            KeychainHelper.loadEBSessionId(profileId: profile.id.uuidString) != nil
        }
        guard anyProfileHasEBSession else { return }

        let morning = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
        let evening = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)

        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        // Cadence de base ~2 h pour garder les données à jour à l'ouverture de l'app,
        // indépendamment des notifications. Si une fenêtre de notification (9h/19h − 30 min)
        // arrive avant, on la vise en priorité (données fraîches dans la notif).
        // iOS reste seul juge du moment réel d'exécution (hint, pas une garantie).
        let fallback = Date().addingTimeInterval(2 * 3600)
        let notifWindow = (morning || evening) ? nextNotificationRefreshDate(morning: morning, evening: evening) : nil
        request.earliestBeginDate = [notifWindow, fallback].compactMap { $0 }.min()

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            AppLogger.network.error("BGTask submit error (transactions): \(error.localizedDescription)")
        }
    }

    private func nextNotificationRefreshDate(morning: Bool, evening: Bool) -> Date? {
        let cal = Calendar.current
        let now = Date()
        var candidates: [Date] = []

        func addCandidate(enabled: Bool, hour: Int, minute: Int) {
            guard enabled else { return }
            var comps = cal.dateComponents([.year, .month, .day], from: now)
            comps.hour = hour
            comps.minute = minute
            comps.second = 0
            guard let notifToday = cal.date(from: comps) else { return }
            let notif = notifToday > now ? notifToday : (cal.date(byAdding: .day, value: 1, to: notifToday) ?? notifToday)
            let start = notif.addingTimeInterval(-30 * 60)
            candidates.append(start <= now ? now.addingTimeInterval(60) : start)
        }

        addCandidate(enabled: morning, hour: NotificationScheduler.configuredMorningHour(), minute: NotificationScheduler.configuredMorningMinute())
        addCandidate(enabled: evening, hour: NotificationScheduler.configuredEveningHour(), minute: NotificationScheduler.configuredEveningMinute())

        return candidates.min(by: { $0 < $1 })
    }

    private func handleRefreshTransactions(task: BGAppRefreshTask) {
        scheduleNextSync()

        let lock = NSLock()
        var didComplete = false

        func complete(_ success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !didComplete else { return }
            didComplete = true
            task.setTaskCompleted(success: success)
        }

        task.expirationHandler = { complete(false) }

        Task {
            let ok = await refreshTransactionsIncremental()
            complete(ok)
        }
    }

    @MainActor
    private func refreshTransactionsIncremental() async -> Bool {
        let profiles = ProfileStore.shared.profiles
        let now = Date()

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let baseDir = appSupport.appendingPathComponent("BanquePerso", isDirectory: true)

        var didAttempt = false

        for profile in profiles {
            let pid = profile.id.uuidString
            guard KeychainHelper.loadEBSessionId(profileId: pid) != nil else { continue }

            let lastKey = ProfileStore.defaultsKey("lastBackgroundRefreshDate", profileId: profile.id)
            if let last = UserDefaults.standard.object(forKey: lastKey) as? Date,
               Date().timeIntervalSince(last) < 1800 {
                continue
            }

            didAttempt = true

            // Réutiliser le container existant du ProfileManager si l'app est vivante (foreground
            // ou background suspendu). Évite de créer un second ModelContainer sur le même fichier
            // SQLite — scénario qui peut déclencher quarantineStoreFiles() et vider le store.
            // Fallback vers makeContainer uniquement en cold-start BGTask (app tuée, provider nil).
            let container: ModelContainer
            if let c = containerProvider?(profile) {
                container = c
            } else {
                let storeFile = baseDir.appendingPathComponent(profile.storeRelativePath)
                try? FileManager.default.createDirectory(
                    at: storeFile.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                container = ProfileManager.makeContainer(storeFile: storeFile)
            }
            let ctx = container.mainContext

            let syncStart = Date()
            let importResult = await EnableBankingService.refreshAndImportTransactions(
                modelContext: ctx,
                profileId: pid
            )
            let totalImported = importResult.imported.count
            if totalImported > 0 {
                EnableBankingService.removeGlobalDuplicateTransactions(modelContext: ctx, limit: 1_800, profileId: pid)
                ctx.safeSave()
            }

            // Ne pas écraser lastRefreshDate (throttle foreground) : le foreground doit pouvoir
            // relancer sa propre sync et appeler loadPeriodTransactions pour afficher les données importées ici.
            SyncHistoryStore.append(
                SyncHistoryEntry(
                    date: now,
                    imported: totalImported,
                    durationSeconds: -syncStart.timeIntervalSinceNow,
                    succeeded: importResult.completeness != .failed,
                    trigger: "background"
                ),
                profileId: profile.id
            )

            await ProfileFullSyncCoordinator.runBackgroundPostImport(
                profileId: profile.id,
                modelContext: ctx,
                transactionsAreFresh: importResult.completeness == .complete
            )
            if importResult.completeness == .complete {
                await SmartAlertStore.notifyAfterBackgroundSync(profile: profile, container: container)
            }

            // Le throttle auto-sync s'appuie sur cette date.
            UserDefaults.standard.set(now, forKey: lastKey)
        }

        return didAttempt
    }
}

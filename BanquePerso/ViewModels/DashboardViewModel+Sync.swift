import Foundation
import SwiftUI
import SwiftData

// MARK: - Sync & Lifecycle Tasks

extension DashboardViewModel {

    /// Remplissage complet depuis la base du profil, sans réseau.
    func fillFromDatabase(
        profile: UserProfile, profileManager: ProfileManager, context: ModelContext,
        accounts: [Account], categories: [BanquePerso.Category]
    ) {
        let defaultsProfileId = profileManager.salaryPeriodSourceProfileId(for: profile)
        salaryDay = profileManager.effectiveSalaryDay(for: profile)
        lastSyncDate = UserDefaults.standard.object(forKey: ProfileStore.defaultsKey("lastRefreshDate", profileId: profile.id)) as? Date
        restoreCachedApiBalance(profileId: profile.id)
        refreshSalaryDates(
            context: profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsProfileId
        )
        refreshDerivedCaches(accounts: accounts, categories: categories, context: context)
        if selectedPeriodOffset > maxHistoryOffset { selectedPeriodOffset = maxHistoryOffset }
        loadPeriodTransactions(context: context, accounts: accounts, categories: categories, defaultsProfileId: defaultsProfileId)
        initialSyncDone = true
        withAnimation(AppMotion.easeShort) { dashboardContentVisible = true }
        saveCurrentSnapshot()
        updateDisplayBalance()
    }

    /// Affichage en courbe : on peut changer de profil depuis Analyse ou Patrimoine, sans être passé par Mois.
    /// Sans ce chargement, leurs soldes resteraient à 0.
    static func loadIfNeeded(for profile: UserProfile, profileManager: ProfileManager) {
        let vm = retainedViewModel(forProfileId: profile.id)
        guard !vm.dashboardContentVisible, !vm.hasAppeared else { return }
        vm.activeProfileId = profile.id
        let context = profileManager.containerFor(profile).mainContext
        vm.fillFromDatabase(
            profile: profile, profileManager: profileManager, context: context,
            accounts: (try? context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)]))) ?? [],
            categories: (try? context.fetch(FetchDescriptor<BanquePerso.Category>(sortBy: [SortDescriptor(\BanquePerso.Category.sortOrder)]))) ?? []
        )
    }

    /// - Parameter profileId: ID du profil capturé par l'appelant **avant** tout `await`.
    /// - Parameter force: si `true`, ignore le throttle 5 min (ex. pull-to-refresh).
    func refreshApiBalance(profileId: UUID, force: Bool = false) async {
        guard NetworkMonitor.shared.isConnected else {
            pendingSyncNeeded = true
            return
        }
        let pid = profileId
        let hasEB = KeychainHelper.loadEBSessionId(profileId: pid.uuidString) != nil
        guard hasEB else { return }

        // ⚠️ Les prefs sont scopées par le profileId capturé, pas ProfileStore.shared
        //   qui peut avoir changé après un await.
        let prefs = ProfilePreferencesStore.store(for: pid)

        // Une tâche de fond ou les notifications ont pu enregistrer un solde plus récent que celui en mémoire :
        // le reprendre même si le fetch ci-dessous est throttlé.
        adoptPersistedApiBalance(profileId: pid)

        if !force, fetchedBankBalance != nil, !prefs.canFetchBalance() {
            return
        }

        let apiBalance = await services.banking.fetchTotalBalanceFromAPI(profileId: pid, forceRefresh: force)
        guard !Task.isCancelled else { return }
        if apiBalance != 0 {
            if fetchedBankBalance != apiBalance { fetchedBankBalance = apiBalance } // (#refresh-idempotent)
            prefs.setLastApiBalance(apiBalance)
        } else {
            // Échec de lecture : garder le dernier solde connu, ne pas le marquer comme « frais »,
            // seulement espacer la prochaine tentative (throttle 5 min).
            prefs.lastBalanceFetchDate = Date()
            if hasLinkedAccounts, force || fetchedBankBalance == nil {
                let fallback = linkedAccountsBalance
                fetchedBankBalance = fallback
                // Persister le fallback : sinon au cold launch restoreCachedApiBalance garde un vieux cache
                // ou zéro ambigu alors que l'UI avait affiché la somme des comptes liés.
                prefs.setLastApiBalance(fallback)
            }
        }
        // fetchedBankBalance vient d'être mis à jour : recalcule upcomingBalance + projectedBalance + displayBalance.
        refreshUpcomingBalanceCache()
        updateDisplayBalance()
    }

    /// Synchro automatique (ouverture, retour dans l'app) : opérations **puis** solde, jamais l'inverse.
    ///
    /// Le solde est relu toutes les 5 min mais les opérations toutes les 30 min. Entre les deux, une charge tout juste
    /// débitée faisait baisser le solde tout en restant « à payer » : elle était déduite deux fois du solde après
    /// charges, jusqu'au pull-to-refresh. Si le solde n'est plus celui de la dernière synchro des opérations,
    /// on récupère donc les opérations sans attendre le throttle.
    func performAutoSyncThenBalance(
        context: ModelContext,
        salaryDetectionContext: ModelContext,
        accounts: [Account],
        categories: [BanquePerso.Category],
        profileId: UUID,
        salaryDay: Int,
        defaultsProfileId: UUID
    ) async {
        await performAutoSync(
            context: context,
            salaryDetectionContext: salaryDetectionContext,
            accounts: accounts,
            categories: categories,
            force: false,
            profileId: profileId,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsProfileId
        )
        guard !Task.isCancelled else { return }
        await refreshApiBalance(profileId: profileId)
        guard !Task.isCancelled else { return }

        let prefs = ProfilePreferencesStore.store(for: profileId)
        guard let balance = fetchedBankBalance,
              prefs.isBalanceAheadOfTransactions(balance),
              lastBalanceMismatchSync.map({ Date().timeIntervalSince($0) >= 300 }) ?? true
        else { return }
        lastBalanceMismatchSync = Date()
        await performAutoSync(
            context: context,
            salaryDetectionContext: salaryDetectionContext,
            accounts: accounts,
            categories: categories,
            force: true,
            profileId: profileId,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsProfileId
        )
    }

    /// - Parameter profileId: ID du profil capturé par l'appelant **avant** tout `await`.
    ///   Obligatoire pour éviter que `ProfileStore.shared.activeProfile` soit lu après un switch de profil.
    func performAutoSync(
        context: ModelContext,
        salaryDetectionContext: ModelContext,
        accounts: [Account],
        categories: [BanquePerso.Category],
        force: Bool = false,
        profileId: UUID,
        salaryDay: Int,
        defaultsProfileId: UUID
    ) async {
        guard !isSyncingInBackground else { return }
        isSyncingInBackground = true
        defer { isSyncingInBackground = false }

        // Le profileId est capturé par l'appelant AVANT tout await — ne jamais relire ProfileStore ici.
        let syncProfileId = profileId

        let result = await autoSyncIfNeeded(context: context, force: force, profileId: syncProfileId)

        // Pas de guard sur le profil actif : les tâches de sync de tous les profils (pager multi-profil)
        // tournent en parallèle dès le lancement. La tâche est annulée par `cancelAllLifecycleTasks`
        // dans `onDisappear` si l'utilisateur quitte le profil avant la fin du sync.

        if let syncDate = result.syncDate {
            lastSyncDate = syncDate
            pendingSyncNeeded = false
        }

        // Même si la sync API est throttlée (syncDate == nil), recharger les transactions
        // depuis SwiftData : le BGTask peut avoir importé de nouvelles données en arrière-plan.
        guard result.didRun else {
            adoptPersistedApiBalance(profileId: syncProfileId)
            refreshSalaryDatesIfNeeded(
                context: salaryDetectionContext,
                salaryDay: salaryDay,
                defaultsProfileId: defaultsProfileId
            )
            loadPeriodTransactions(
                context: context,
                accounts: accounts,
                categories: categories,
                defaultsProfileId: defaultsProfileId,
                hadNewTransactions: false
            )
            return
        }

        await runPostImportPipelineLikePull(
            profileId: syncProfileId,
            context: context,
            salaryDetectionContext: salaryDetectionContext,
            accounts: accounts,
            categories: categories,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsProfileId,
            hadNewTransactions: result.imported > 0,
            transactionsAreFresh: result.isComplete,
            hasEB: KeychainHelper.loadEBSessionId(profileId: syncProfileId.uuidString) != nil
        )
    }

    /// Annule refresh solde + sync planifiés au retour au premier plan (nouvelle transition avant la fin du debounce).
    func cancelSceneLifecycleRefresh() {
        sceneLifecycleRefreshTask?.cancel()
        sceneLifecycleRefreshTask = nil
    }

    func cancelOnAppearAutoSyncTask() {
        onAppearAutoSyncTask?.cancel()
        onAppearAutoSyncTask = nil
    }

    /// Annule tout travail async « dashboard » (pull, retour app, onAppear).
    func cancelAllLifecycleTasks() {
        cancelSceneLifecycleRefresh()
        cancelOnAppearAutoSyncTask()
    }

    /// Debounce + annulation : évite plusieurs `Task` concurrentes (refresh API + sync + save) lors d'aller-retours rapides app / arrière-plan.
    func scheduleSceneActiveRefresh(
        profileId: UUID,
        context: ModelContext,
        salaryDetectionContext: ModelContext,
        salaryDay: Int,
        defaultsProfileId: UUID
    ) {
        sceneLifecycleRefreshTask?.cancel()
        sceneLifecycleRefreshTask = Task { @MainActor in
            // Une tâche annulée a déjà été remplacée : ne pas effacer la référence de la nouvelle.
            defer { if !Task.isCancelled { sceneLifecycleRefreshTask = nil } }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }

            // Au lancement, `onAppear` fait déjà exactement ce travail : l'attendre plutôt que tout refaire en double.
            if let onAppearTask = onAppearAutoSyncTask {
                await onAppearTask.value
                return
            }

            let accDescriptor = FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)])
            let catDescriptor = FetchDescriptor<BanquePerso.Category>(sortBy: [SortDescriptor(\BanquePerso.Category.sortOrder)])
            let accounts = (try? context.fetch(accDescriptor)) ?? []
            let categories = (try? context.fetch(catDescriptor)) ?? []

            isSceneLifecycleRefreshRunning = true
            defer { isSceneLifecycleRefreshRunning = false }

            await performAutoSyncThenBalance(
                context: context,
                salaryDetectionContext: salaryDetectionContext,
                accounts: accounts,
                categories: categories,
                profileId: profileId,
                salaryDay: salaryDay,
                defaultsProfileId: defaultsProfileId
            )
            guard !Task.isCancelled else { return }
            refreshCarryOver(context: context, defaultsProfileId: defaultsProfileId)
            saveCurrentSnapshot()
        }
    }

    /// Auto-sync au premier affichage (throttle interne 30 min) + fetch solde si besoin.
    func runOnAppearAutoSync(
        context: ModelContext,
        salaryDetectionContext: ModelContext,
        accounts: [Account],
        categories: [BanquePerso.Category],
        profileId: UUID,
        salaryDay: Int,
        defaultsProfileId: UUID
    ) {
        onAppearAutoSyncTask?.cancel()
        onAppearAutoSyncTask = Task { @MainActor in
            isOnAppearAutoSyncRunning = true
            defer {
                isOnAppearAutoSyncRunning = false
                if !Task.isCancelled { onAppearAutoSyncTask = nil }
            }
            await performAutoSyncThenBalance(
                context: context,
                salaryDetectionContext: salaryDetectionContext,
                accounts: accounts,
                categories: categories,
                profileId: profileId,
                salaryDay: salaryDay,
                defaultsProfileId: defaultsProfileId
            )
            guard !Task.isCancelled else { return }
            refreshCarryOver(context: context, defaultsProfileId: defaultsProfileId)
            saveCurrentSnapshot()
        }
    }

    // MARK: - Auto Sync

    /// - Returns: `didRun` = un import a été tenté ; `isComplete` = tous les comptes ont répondu ;
    ///   `syncDate` = nil si throttlé ou si la banque n'a pas répondu.
    func autoSyncIfNeeded(context: ModelContext, force: Bool = false, profileId: UUID) async -> (imported: Int, didRun: Bool, isComplete: Bool, syncDate: Date?) {
        guard NetworkMonitor.shared.isConnected else {
            pendingSyncNeeded = true
            return (0, false, false, nil)
        }
        let pid = profileId
        // Vérifier la session EB et le token Finary pour le profil capturé (pas le profil actif)
        let hasEB = KeychainHelper.loadEBSessionId(profileId: pid.uuidString) != nil
        let hasFinary = KeychainHelper.loadFinaryJWT(profileId: pid.uuidString) != nil
        guard hasEB || hasFinary else { return (0, false, false, nil) }
        let prefs = ProfilePreferencesStore.store(for: pid)
        if !force, !prefs.canAutoSync() || !prefs.canRetryFailedSync() { return (0, false, false, nil) }

        var totalImported = 0
        var syncSucceeded = true
        var isComplete = true
        let syncStart = Date()

        if hasEB {
            let result = await services.banking.refreshAndImportTransactions(modelContext: context, profileId: pid.uuidString)
            totalImported += result.imported.count
            syncSucceeded = result.completeness != .failed
            isComplete = result.completeness == .complete
        }

        // Nettoyer les doublons potentiels créés pendant le sync (PDNG Boursorama)
        if totalImported > 0 {
            services.banking.removeGlobalDuplicateTransactions(modelContext: context, profileId: pid)
            context.safeSave(origin: "autoSyncIfNeeded")
        }

        // Ne mettre à jour lastRefreshDate que si le sync a abouti (évite de bloquer le retry 30 min en cas d'erreur)
        let now = Date()
        if syncSucceeded {
            prefs.lastRefreshDate = now
            prefs.lastFailedSyncDate = nil
        } else {
            prefs.lastFailedSyncDate = now
        }

        // Historique des syncs
        SyncHistoryStore.append(
            SyncHistoryEntry(
                date: now,
                imported: totalImported,
                durationSeconds: -syncStart.timeIntervalSinceNow,
                succeeded: syncSucceeded,
                trigger: "auto"
            ),
            profileId: pid
        )

        // La pastille « nouvelles opérations » est mise à jour par l'import lui-même (`NewTransactionBadge`).
        return (totalImported, true, isComplete, syncSucceeded ? now : nil)
    }

    func canRetrySyncAfterReconnect(now: Date = Date()) -> Bool {
        guard let last = lastReconnectRetryAttempt else { return true }
        return now.timeIntervalSince(last) >= 60
    }

    func markReconnectRetryAttempt(now: Date = Date()) {
        lastReconnectRetryAttempt = now
    }

    var syncFreshnessText: String? {
        guard let last = lastSyncDate else { return "Dernière sync : jamais" }
        let seconds = Date().timeIntervalSince(last)
        guard seconds >= 24 * 3600 else { return nil }
        let days = Int(seconds / (24 * 3600))
        if days <= 1 { return "Dernière sync : il y a 1 jour" }
        return "Dernière sync : il y a \(days) jours"
    }

    /// Chaîne post-import partagée avec le pull-to-refresh : salaires, caches dérivés, solde API, période, persistance.
    func runPostImportPipelineLikePull(
        profileId: UUID,
        context: ModelContext,
        salaryDetectionContext: ModelContext,
        accounts: [Account],
        categories: [BanquePerso.Category],
        salaryDay: Int,
        defaultsProfileId: UUID,
        hadNewTransactions: Bool,
        transactionsAreFresh: Bool = true,
        hasEB: Bool
    ) async {
        refreshSalaryDates(context: salaryDetectionContext, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
        if hasEB {
            refreshDerivedCaches(accounts: accounts, categories: categories, context: context)
            await refreshApiBalance(profileId: profileId, force: true)
            if transactionsAreFresh, let balance = fetchedBankBalance {
                ProfilePreferencesStore.store(for: profileId).balanceAtLastTransactionSync = balance
            }
        }
        loadPeriodTransactions(
            context: context,
            accounts: accounts,
            categories: categories,
            defaultsProfileId: defaultsProfileId,
            hadNewTransactions: hadNewTransactions
        )
    }
}

// MARK: - Post-import sans ViewModel (sync arrière-plan)

enum ProfileFullSyncCoordinator {

    /// Somme des soldes des comptes liés (même filtre que `refreshDerivedCaches` : `finaryAccountId` non vide).
    static func linkedAccountsBalanceSum(from accounts: [Account]) -> Double {
        let linked = accounts.filter { !$0.isHidden && !($0.finaryAccountId ?? "").isEmpty }
        return linked.reduce(0) { $0 + $1.balance }
    }

    /// Persiste le solde bancaire agrégé (API ou repli comptes liés) sans dépendre du `DashboardViewModel`.
    @MainActor
    /// - Parameter transactionsAreFresh: les opérations viennent d'être importées avec succès (solde et opérations cohérents).
    static func persistApiBalanceForProfile(profileId: UUID, accounts: [Account], transactionsAreFresh: Bool = false) async {
        guard NetworkMonitor.shared.isConnected else { return }
        guard KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil else { return }

        let api = await EnableBankingService.fetchTotalBalanceFromAPI(profileId: profileId, forceRefresh: true)
        let hasLinked = accounts.contains { !$0.isHidden && !($0.finaryAccountId ?? "").isEmpty }
        let fallback = linkedAccountsBalanceSum(from: accounts)

        let value: Double
        if api != 0 {
            value = api
        } else if hasLinked {
            value = fallback
        } else {
            return
        }
        let prefs = ProfilePreferencesStore.store(for: profileId)
        prefs.setLastApiBalance(value)
        if transactionsAreFresh { prefs.balanceAtLastTransactionSync = value }
    }

    /// Après import EB en arrière-plan : livrets manuels, solde API en UserDefaults, save SwiftData.
    @MainActor
    static func runBackgroundPostImport(profileId: UUID, modelContext: ModelContext, transactionsAreFresh: Bool) async {
        EnableBankingService.syncManualLivretCredits(modelContext: modelContext, profileId: profileId)
        let accDescriptor = FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)])
        let accounts = (try? modelContext.fetch(accDescriptor)) ?? []
        await persistApiBalanceForProfile(
            profileId: profileId,
            accounts: accounts,
            transactionsAreFresh: transactionsAreFresh
        )
        modelContext.safeSave(origin: "runBackgroundPostImport")
    }
}

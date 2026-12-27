import Foundation
import SwiftData

/// Centralise tout ce qui doit se passer au démarrage :
/// - migrations / correctifs (SwiftData)
/// - correctif récurrence auto
/// - scheduling des notifications (rappels + rafraîchissement BG)
@MainActor
final class StartupManager {
    static let shared = StartupManager()

    private init() {}

    /// Évite de pousser un snapshot widget vide (nom sans solde) avant la fin des migrations / état SwiftData.
    private(set) var initialSetupCompleted = false

    /// Exécuté à chaque ouverture (profil actif).
    /// Le but est d'éviter de bloquer le `onAppear` en découpant les opérations (avec `Task.yield()`).
    func performInitialSetup(container: ModelContainer) async {
        // 1) Correctif / migrations
        await applyAutoRecurringFixIfNeeded(container: container)
        await seedDefaultCategoriesIfNeeded(container: container)
        await seedMissingDefaultCategoryTemplatesIfNeeded(container: container)
        #if DEBUG
        DemoDataSeeder.seedIfNeeded(container: container)
        #endif
        await migrateCategoryColorsIfNeeded(container: container)
        await migrateNoteMerchantIfNeeded(container: container)

        // 1b) Nettoyage des transactions dupliquées (si UID EB a changé entre sessions).
        await removeDuplicateTransactionsIfNeeded(container: container)

        // 2) Lock d'écran
        // -> géré à part dans `App` pour un rendu immédiat.

        // 3) Taux de change
        if CurrencyService.ratesAreStale {
            Task { await CurrencyService.updateRates() }
        }

        // 4) Rappels factures
        BillReminderService.scheduleReminders(context: container.mainContext)

        initialSetupCompleted = true
    }

    /// Gère la planification liée aux notifications quand l'app repasse en `active`.
    func handleActiveScene() {
        let morning = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyMorning)
        let evening = UserDefaults.standard.bool(forKey: NotificationScheduler.userDefaultsKeyEvening)

        if morning || evening {
            Task {
                let balances = await NotificationScheduler.refreshAllProfileBalances()
                guard !balances.isEmpty else { return }
                if morning { NotificationScheduler.scheduleBalanceMorning(balances: balances) }
                if evening { NotificationScheduler.scheduleBalanceEvening(balances: balances) }
            }
        }

        BackgroundBalanceRefreshManager.shared.scheduleNextRefresh()
        BackgroundTransactionSyncManager.shared.scheduleNextSync()
    }

    /// Gère la planification liée aux notifications quand l'app repasse en `background`.
    func handleBackgroundScene() {
        BackgroundBalanceRefreshManager.shared.scheduleNextRefresh()
        BackgroundTransactionSyncManager.shared.scheduleNextSync()
    }

    // MARK: - Nettoyage des transactions dupliquées
    private func removeDuplicateTransactionsIfNeeded(container: ModelContainer) async {
        // Récent uniquement : l'historique complet est déjà dédoublonné par la synchro complète après une reconnexion.
        EnableBankingService.removeGlobalDuplicateTransactions(modelContext: container.mainContext, limit: 1_800)
        if container.mainContext.hasChanges { container.mainContext.safeSave(origin: "startupDedup") }
        await Task.yield()
    }

    // MARK: - Correctif automatique : abonnements (mots-clés) → récurrence mensuelle
    private func applyAutoRecurringFixIfNeeded(container: ModelContainer) async {
        let key = "autoRecurringFixApplied_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        let context = container.mainContext
        // On limite à 2 ans pour rester léger.
        let twoYearsAgo = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? Date.distantPast
        var descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= twoYearsAgo
        })
        descriptor.fetchLimit = 5000

        let txs = (try? context.fetch(descriptor)) ?? []

        var didChange = false
        for (idx, t) in txs.enumerated() {
            if t.applyForcedMonthlyRecurringIfNeeded() {
                didChange = true
            }
            // Rend la boucle coopérative (évite un freeze sur bases déjà grosses).
            if idx.isMultiple(of: 250) { await Task.yield() }
        }

        if didChange { context.safeSave() }
        UserDefaults.standard.set(true, forKey: key)
    }

    // MARK: - Initialisation des catégories par défaut
    private func seedDefaultCategoriesIfNeeded(container: ModelContainer) async {
        let context = container.mainContext
        let descriptor = FetchDescriptor<Category>()
        let existing = (try? context.fetch(descriptor)) ?? []
        guard existing.isEmpty else { return }

        for category in Category.defaults {
            context.insert(category)
        }
        context.safeSave()
        // Pas besoin de yield : set très petit.
    }

    /// Ajoute les catégories manquantes (ex. Boucher, Primeur…) si la base existait avant les nouveaux modèles.
    private func seedMissingDefaultCategoryTemplatesIfNeeded(container: ModelContainer) async {
        let context = container.mainContext
        let descriptor = FetchDescriptor<Category>()
        let existing = (try? context.fetch(descriptor)) ?? []
        let existingNames = Set(existing.map { $0.name })
        var didInsert = false
        for template in Category.defaults where !existingNames.contains(template.name) {
            let copy = Category(
                name: template.name,
                icon: template.icon,
                colorHex: template.colorHex,
                isDefault: template.isDefault,
                sortOrder: template.sortOrder
            )
            context.insert(copy)
            didInsert = true
        }
        if didInsert { context.safeSave() }
        await Task.yield()
    }

    // MARK: - Migration des couleurs de catégories vers la palette douce
    private func migrateCategoryColorsIfNeeded(container: ModelContainer) async {
        let migrationKey = "categoryColorsMigrated_v2"
        guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }

        let oldToNew: [String: String] = [
            "#FF6B6B": "#E07A5F",
            "#FF8E53": "#C1846B",
            "#4ECDC4": "#5B9A8B",
            "#45B7D1": "#6B8AA3",
            "#96CEB4": "#81B29A",
            "#FFEAA7": "#D4A373",
            "#DDA0DD": "#A78BBA",
            "#98D8C8": "#7CAFA4",
            "#F7DC6F": "#D4C27A",
            "#82E0AA": "#2D6A4F",
            "#AEB6BF": "#9CA3AF",
        ]

        let context = container.mainContext
        let descriptor = FetchDescriptor<Category>()
        guard let categories = try? context.fetch(descriptor) else { return }

        var changed = false
        for (idx, cat) in categories.enumerated() {
            let upper = cat.colorHex.uppercased()
            if let newHex = oldToNew[upper] {
                cat.colorHex = newHex
                changed = true
            }
            if idx.isMultiple(of: 200) { await Task.yield() }
        }

        if changed { context.safeSave() }
        UserDefaults.standard.set(true, forKey: migrationKey)
    }

    // MARK: - Migration note / merchant (note = libellé complet, merchant = 1ère partie)
    private func migrateNoteMerchantIfNeeded(container: ModelContainer) async {
        let key = "noteMerchantMigrated_v1"
        guard !UserDefaults.standard.bool(forKey: key) else {
            await migrateNoteMerchantVir(container: container)
            return
        }

        let context = container.mainContext
        let descriptor = FetchDescriptor<Transaction>()
        guard let all = try? context.fetch(descriptor) else { return }

        var changed = false
        for (idx, tx) in all.enumerated() where tx.note == tx.merchant && tx.note.contains(" · ") {
            let parts = tx.note
                .components(separatedBy: " · ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            if let virPart = parts.first(where: { $0.range(of: "VIR", options: .caseInsensitive) != nil }) {
                tx.merchant = virPart
                changed = true
            } else if let first = parts.first, first != tx.merchant {
                tx.merchant = first
                changed = true
            }

            if idx.isMultiple(of: 500) { await Task.yield() }
        }

        if changed { context.safeSave() }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Met à jour merchant pour les transactions contenant « VIR » :
    /// mettre le segment VIR dans merchant (après mise à jour de merchantPart).
    private func migrateNoteMerchantVir(container: ModelContainer) async {
        let key = "noteMerchantVirMigrated_v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        let context = container.mainContext
        let descriptor = FetchDescriptor<Transaction>()
        guard let all = try? context.fetch(descriptor) else { return }

        var changed = false
        for (idx, tx) in all.enumerated()
            where tx.note.contains(" · ") && tx.note.range(of: "VIR", options: .caseInsensitive) != nil {

            let parts = tx.note
                .components(separatedBy: " · ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }

            if let virPart = parts.first(where: { $0.range(of: "VIR", options: .caseInsensitive) != nil }),
               virPart != tx.merchant {
                tx.merchant = virPart
                changed = true
            }

            if idx.isMultiple(of: 500) { await Task.yield() }
        }

        if changed { context.safeSave() }
        UserDefaults.standard.set(true, forKey: key)
    }
}


import Foundation
import Observation
import SwiftData

/// Joue un événement bancaire puis un retour dans l'app, et compare l'accueil à ce que la banque simulée dit vraiment.
@Observable
@MainActor
final class SimulatedBankRunner {

    static let shared = SimulatedBankRunner()

    enum Scenario: String, CaseIterable, Identifiable {
        case chargeDebited, pendingPurchase, purchaseBooked, backgroundCharge, priceIncrease, bankDown, silentAccount, bigSync

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chargeDebited: return "Une charge est débitée"
            case .pendingPurchase: return "Un achat carte arrive en attente"
            case .purchaseBooked: return "L'achat en attente est débité"
            case .backgroundCharge: return "Une charge arrive app fermée"
            case .priceIncrease: return "Une charge augmente de 8 %"
            case .bankDown: return "La banque ne répond plus"
            case .silentAccount: return "Un seul compte ne répond pas"
            case .bigSync: return "Grosse synchro (600 opérations)"
            }
        }

        var subtitle: String {
            switch self {
            case .chargeDebited: return "Le solde baisse, le solde après charges ne bouge pas, pastille +1."
            case .pendingPurchase: return "Le solde ne bouge pas, le solde après charges baisse, pastille +1."
            case .purchaseBooked: return "Le solde baisse, et la pastille ne doit pas se rallumer."
            case .backgroundCharge: return "Import par la tâche de fond, puis ouverture de l'app."
            case .priceIncrease: return "Reconnue comme payée : l'ancien montant n'est plus retiré du solde après charges."
            case .bankDown: return "Les montants affichés doivent rester les mêmes."
            case .silentAccount: return "Son dernier solde connu doit rester compté."
            case .bigSync: return "Démarre dans 5 s : affiche le profil de test sur l'accueil et fais défiler."
            }
        }

        func isPossible(_ bank: SimulatedBank) -> Bool {
            switch self {
            case .chargeDebited, .backgroundCharge, .priceIncrease: return bank.hasUnpaidCharge
            case .purchaseBooked: return bank.hasPendingPurchase
            default: return true
            }
        }

        /// `nil` : non vérifié (l'accueil est à l'écran pendant la grosse synchro, il vide la pastille).
        var expectedNewBadges: Int? {
            switch self {
            case .chargeDebited, .pendingPurchase, .backgroundCharge, .priceIncrease: return 1
            case .purchaseBooked, .bankDown, .silentAccount: return 0
            case .bigSync: return nil
            }
        }

        /// Temps écoulé depuis la dernière synchro. 6 min : le solde est relu mais pas les opérations (toutes les 30 min),
        /// le cas qui faussait le solde après charges.
        fileprivate var minutesSinceLastSync: Double {
            self == .chargeDebited ? 6 : 31
        }
    }

    struct Outcome: Identifiable {
        let id = UUID()
        let scenario: Scenario
        let balance: (shown: Double, expected: Double)
        let afterCharges: (shown: Double, expected: Double)
        let newBadges: (shown: Int, expected: Int?)
        let seconds: Double
        /// Plus longue période pendant laquelle l'écran ne pouvait pas se rafraîchir.
        let longestFreezeMs: Int

        var isBalanceOK: Bool { abs(balance.shown - balance.expected) < 0.005 }
        var isAfterChargesOK: Bool { abs(afterCharges.shown - afterCharges.expected) < 0.005 }
        var areBadgesOK: Bool { newBadges.expected.map { $0 == newBadges.shown } ?? true }
        var isOK: Bool { isBalanceOK && isAfterChargesOK && areBadgesOK }
    }

    private(set) var running: Scenario?
    private(set) var outcomes: [Outcome] = []

    func clearOutcomes() { outcomes = [] }

    // MARK: - Mise en place

    /// Connecte la banque simulée au profil et importe son historique. `false` en cas d'échec.
    func setUp(profileId: UUID, context: ModelContext) async -> Bool {
        let bank = SimulatedBank.seeded()
        guard bank.connect(profileId: profileId) else { return false }
        let pid = profileId.uuidString
        guard case .success = await EnableBankingService.syncAccountsAndTransactions(modelContext: context, profileId: pid) else {
            return false
        }
        // L'utilisateur marque normalement ses charges à la main.
        let chargeLabels = Set(SimulatedBank.charges.map(\.label))
        for tx in (try? context.fetch(FetchDescriptor<Transaction>())) ?? [] where chargeLabels.contains(tx.note) {
            tx.isRecurrent = true
            tx.recurrenceFrequency = .monthly
        }
        context.safeSave(origin: "simulatedBankSetUp")
        await ProfileFullSyncCoordinator.runBackgroundPostImport(profileId: profileId, modelContext: context, transactionsAreFresh: true)
        ProfilePreferencesStore.store(for: profileId).lastRefreshDate = Date()
        return true
    }

    // MARK: - Scénario

    @discardableResult
    func run(_ scenario: Scenario, profileId: UUID, context: ModelContext, delaySeconds: Double = 0) async -> Outcome? {
        guard running == nil, var bank = SimulatedBank.load(profileId: profileId), scenario.isPossible(bank) else { return nil }
        running = scenario
        defer { running = nil }
        if delaySeconds > 0 { try? await Task.sleep(for: .seconds(delaySeconds)) }

        let vm = DashboardViewModel.retainedViewModel(forProfileId: profileId)
        await waitUntilIdle(vm)
        if vm.activeProfileId != profileId { loadDashboard(vm, profileId: profileId, context: context) }
        let prefs = ProfilePreferencesStore.store(for: profileId)
        let badgesBefore = prefs.analyseTabNewTransactionsCount

        switch scenario {
        case .chargeDebited, .backgroundCharge: bank.debitNextCharge()
        case .priceIncrease: bank.debitNextChargeAtNewPrice()
        case .pendingPurchase: bank.addPendingPurchase()
        case .purchaseBooked: bank.bookPendingPurchase()
        case .bankDown: bank.failure = .allAccounts
        case .silentAccount: bank.failure = .secondAccount
        case .bigSync: bank.addBulkHistory(count: 600)
        }
        bank.save(profileId: profileId)
        elapse(minutes: scenario.minutesSinceLastSync, profileId: profileId, vm: vm)

        let freezes = MainThreadWatch()
        let start = Date()
        if scenario == .backgroundCharge {
            await runBackgroundTaskImport(profileId: profileId, context: context)
        }
        // Exactement ce que fait l'accueil au retour dans l'app.
        vm.scheduleSceneActiveRefresh(
            profileId: profileId,
            context: context,
            salaryDetectionContext: context,
            salaryDay: vm.salaryDay,
            defaultsProfileId: profileId
        )
        await vm.sceneLifecycleRefreshTask?.value
        let seconds = Date().timeIntervalSince(start)
        // Le nettoyage des doublons et la catégorisation suivent l'import : ils ne doivent rien changer aux montants.
        try? await Task.sleep(for: .seconds(1))
        await waitUntilIdle(vm)

        if bank.failure != nil {
            bank.failure = nil
            bank.save(profileId: profileId)
        }

        let outcome = Outcome(
            scenario: scenario,
            balance: (vm.displayBalance, bank.expectedBalance),
            afterCharges: (vm.projectedBalance, bank.expectedBalanceAfterCharges),
            newBadges: (prefs.analyseTabNewTransactionsCount - badgesBefore, scenario.expectedNewBadges),
            seconds: seconds,
            longestFreezeMs: freezes.stop()
        )
        outcomes.insert(outcome, at: 0)
        return outcome
    }

    private func waitUntilIdle(_ vm: DashboardViewModel) async {
        for _ in 0..<300 where vm.shouldDeferBackgroundContextSave {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Accueil de ce profil jamais affiché depuis le lancement : le remplir depuis la base.
    private func loadDashboard(_ vm: DashboardViewModel, profileId: UUID, context: ModelContext) {
        vm.activeProfileId = profileId
        vm.restoreCachedApiBalance(profileId: profileId)
        vm.refreshSalaryDates(context: context, salaryDay: vm.salaryDay, defaultsProfileId: profileId)
        let accounts = (try? context.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        vm.refreshDerivedCaches(accounts: accounts, categories: categories, context: context)
        vm.loadPeriodTransactions(context: context, accounts: accounts, categories: categories, defaultsProfileId: profileId)
    }

    private func elapse(minutes: Double, profileId: UUID, vm: DashboardViewModel) {
        let past = Date().addingTimeInterval(-minutes * 60)
        let prefs = ProfilePreferencesStore.store(for: profileId)
        prefs.lastRefreshDate = past
        prefs.lastBalanceFetchDate = past
        prefs.lastFailedSyncDate = nil
        vm.lastBalanceMismatchSync = nil
        EnableBankingService.expireBalanceCache(profileId: profileId)
    }

    /// Mêmes étapes que `BackgroundBalanceRefreshManager`.
    private func runBackgroundTaskImport(profileId: UUID, context: ModelContext) async {
        let pid = profileId.uuidString
        let result = await EnableBankingService.refreshAndImportTransactions(modelContext: context, profileId: pid)
        if !result.imported.isEmpty {
            EnableBankingService.removeGlobalDuplicateTransactions(modelContext: context, limit: 1_800, profileId: pid)
            context.safeSave(origin: "simulatedBackgroundImport")
        }
        await ProfileFullSyncCoordinator.runBackgroundPostImport(
            profileId: profileId,
            modelContext: context,
            transactionsAreFresh: result.completeness == .complete
        )
    }
}

/// Mesure le plus long blocage du thread principal entre sa création et `stop()`.
@MainActor
private final class MainThreadWatch {
    private var longest: TimeInterval = 0
    private var task: Task<Void, Never>?

    init() {
        task = Task { @MainActor [weak self] in
            var last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                let now = Date()
                guard let self else { return }
                self.longest = max(self.longest, now.timeIntervalSince(last) - 0.016)
                last = now
            }
        }
    }

    func stop() -> Int {
        task?.cancel()
        return Int((longest * 1000).rounded())
    }
}

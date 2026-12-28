import Foundation
import SwiftData
import SwiftUI


/// ViewModel pour DashboardView : centralise les données, la logique métier
/// et les caches dérivés. Utilise @Observable (iOS 17+) pour un tracking
/// automatique des propriétés — la vue n'a plus qu'à rendre l'UI.
@Observable
@MainActor
final class DashboardViewModel {
    // MARK: - Reliquat auto (délégation vers DashboardCarryOverStore)

    /// Efface toutes les clés UserDefaults du reliquat auto pour un profil (ex. reset données).
    /// Conservé comme point d'entrée public pour SettingsView.
    static func clearPersistedAutoCarryOver(for profileId: UUID) {
        DashboardCarryOverStore.clearPersisted(for: profileId)
    }

    // MARK: - Instance par profil (survit au recyclage du pager horizontal)

    /// SwiftUI peut détruire/recréer `DashboardView` hors écran ; un `@State private var vm = DashboardViewModel()`
    /// repartait alors de zéro (`profileCache` vide, `hasAppeared` faux) → rechargement complet et « solde après charges » recalculé.
    private static var retainedViewModelsByProfileId: [UUID: DashboardViewModel] = [:]

    /// Une seule instance par profil pour l’accueil multi-profils, même si la vue est recyclée.
    static func retainedViewModel(forProfileId id: UUID) -> DashboardViewModel {
        if let existing = retainedViewModelsByProfileId[id] {
            return existing
        }
        let vm = DashboardViewModel()
        retainedViewModelsByProfileId[id] = vm
        return vm
    }

    /// Appeler quand un profil est supprimé (libère la mémoire et évite un état résiduel).
    static func releaseRetainedViewModel(forProfileId id: UUID) {
        retainedViewModelsByProfileId[id]?.cancelAllLifecycleTasks()
        retainedViewModelsByProfileId[id] = nil
    }

    /// Restauration JSON / remplacement massif des profils : évite d’associer d’anciens VMs aux nouvelles bases.
    static func releaseAllRetainedViewModels() {
        retainedViewModelsByProfileId.removeAll(keepingCapacity: false)
    }

    /// Reliquat enregistré par début de période (jour, timestamp 1970 du startOfDay).
    /// Conservé comme point d'entrée public pour ChartsView.
    static func reliquatHistory(for profileId: UUID) -> [String: Double] {
        DashboardCarryOverStore.history(for: profileId)
    }

    // MARK: - Normalisation des libellés

    /// Clé de déduplication normalisée pour un libellé.
    /// Délègue à LabelNormalizer (centralisation, suppression de la duplication).
    static func normalizedLabelKey(for title: String) -> String {
        LabelNormalizer.normalizedKeyForDeduplication(title)
    }

    // MARK: - Synced from @AppStorage

    var salaryDay: Int = 1

    // MARK: - Data State

    var selectedPeriodOffset: Int = 0
    var periodTransactions: [Transaction] = []
    var cachedSalaryDates: [Date] = []
    var recurringChargesPerMonth: Double = 0
    var cachedRecurringRemaining: Double = 0
    /// Équivalent mensuel des remboursements récurrents (mutuelle, participation employeur…).
    var recurringRefundsPerMonth: Double = 0
    /// Remboursements récurrents pas encore reçus sur la période — ajoutés au solde après charges.
    var cachedRecurringRefundsRemaining: Double = 0
    /// Solde après charges — propriété stockée pour éviter les animations parasites SwiftUI.
    /// Mis à jour uniquement via updateProjectedBalance() quand la valeur change réellement.
    var projectedBalance: Double = 0
    /// Solde bancaire affiché sur la carte — propriété stockée pour éviter les animations parasites SwiftUI.
    /// Mis à jour uniquement via updateDisplayBalance() quand la valeur change réellement.
    var displayBalance: Double = 0
    var upcomingTransactions: [Transaction] = []
    /// Debug : informations sur le calcul "Transactions à venir" (compteurs et exclusions).
    var upcomingDebugInfoText: String = ""
    var lastSyncDate: Date?
    var pendingSyncNeeded = false
    var isSyncingInBackground = false
    /// True pendant le Task auto-sync lancé depuis `onAppear` (évite save concurrent au passage background).
    var isOnAppearAutoSyncRunning = false
    /// True pendant le refresh solde + sync séquentiels après debounce (scene active / retour app).
    var isSceneLifecycleRefreshRunning = false
    /// Annule les travaux async du cycle de vie (retour app rapide, changement d’onglet).
    var sceneLifecycleRefreshTask: Task<Void, Never>?
    var onAppearAutoSyncTask: Task<Void, Never>?
    var lastReconnectRetryAttempt: Date?
    /// Dernière synchro forcée parce que le solde avait bougé sans ses opérations (anti-boucle).
    var lastBalanceMismatchSync: Date?
    /// Empreinte des données du dernier calcul des récurrences / du reliquat : évite de tout recalculer si rien n'a changé.
    private var lastRecurringSignature: Int?
    private var lastCarryOverSignature: Int?
    private var lastSalaryDatesSignature: Int?

    /// Évite `ModelContext.save()` au même moment qu’une sync SwiftData — cause fréquente de crash au passage app → arrière-plan rapide.
    /// Inclut `isShowingBalanceSyncSpinner` : ce flag est `true` dès le geste pull-to-refresh jusqu’à la fin du Task,
    /// couvrant les saves internes aux lignes 416 et 454 de DashboardView.
    var shouldDeferBackgroundContextSave: Bool {
        isSyncingInBackground || isOnAppearAutoSyncRunning || isSceneLifecycleRefreshRunning || isShowingBalanceSyncSpinner
    }

    /// Utilisé pour piloter le loader visuel de la carte solde pendant un pull-to-refresh
    /// (quand on déclenche la sync en tâche de fond).
    var isShowingBalanceSyncSpinner = false
    var hasAppeared = false
    var manualLivretBalances: [UUID: Double] = [:]
    var fetchedBankBalance: Double?
    var pastTransactionKeys: Set<String> = []
    var recurringChargeKeys: Set<String> = []
    var dashboardContentVisible = false
    var initialSyncDone = false
    /// Recalcul différé après `restoreSnapshot` (Task `yield` + charges / upcoming) — évite un montant provisoire.
    private(set) var isPostRestoreProjectedRecalcRunning = false

    /// Skeleton sur « Solde après charges » : uniquement pendant un geste explicite (pull) ou un recalcul
    /// post-restauration snapshot — plus pendant l’auto-sync (le VM par profil reste stable au swipe).
    var shouldShowProjectedBalanceSkeleton: Bool {
        guard isCurrentPeriod, hasProjectedBalanceAdjustments else { return false }
        if isPostRestoreProjectedRecalcRunning { return true }
        return isShowingBalanceSyncSpinner
    }

    func setPostRestoreProjectedRecalcRunning(_ value: Bool) {
        if isPostRestoreProjectedRecalcRunning != value {
            isPostRestoreProjectedRecalcRunning = value
        }
    }
    /// True si le fetch de la période a atteint la limite `FetchLimits.periodTransactions`.
    /// Dans ce cas, les totaux peuvent être sous-estimés. La vue doit afficher un avertissement.
    var periodTransactionsTruncated = false
    /// True si aucun salaire n'a pu être détecté sur ce profil (ni explicite, ni auto-détecté).
    /// La vue peut proposer à l'utilisateur de marquer son salaire ou d'ajouter des mots-clés.
    var hasSalaryDetectionFailure = false

    // MARK: - Services (injection de dépendances)

    /// Conteneur de services injecté en production via `ServiceContainer.shared`.
    /// Remplacez par un mock en tests : `vm.services = ServiceContainer(banking: MockBankingService())`.
    var services: ServiceContainer = .shared

    // MARK: - Sous-store reliquat auto (délégué à DashboardCarryOverStore)

    /// Instance dédiée au reliquat inter-périodes — extrait de DashboardViewModel pour SRP.
    let carryOver = DashboardCarryOverStore()

    /// Début de la période de calcul du reliquat (raccourci vers `carryOver.periodStart`).
    var autoCarryOverPeriodStart: Date? {
        get { carryOver.periodStart }
        set { carryOver.periodStart = newValue }
    }
    /// Montant du reliquat calculé (raccourci vers `carryOver.amount`).
    var autoCarryOverAmount: Double? {
        get { carryOver.amount }
        set { carryOver.amount = newValue }
    }
    /// Salaire détecté en début de période (raccourci vers `carryOver.detectedSalaryAtStart`).
    var autoCarryOverDetectedSalaryAtStart: Double {
        get { carryOver.detectedSalaryAtStart }
        set { carryOver.detectedSalaryAtStart = newValue }
    }
    /// Solde brut au moment du calcul (raccourci vers `carryOver.rawBalanceAtComputation`).
    var autoCarryOverRawBalanceAtComputation: Double {
        get { carryOver.rawBalanceAtComputation }
        set { carryOver.rawBalanceAtComputation = newValue }
    }
    /// Net des autres transactions depuis le début de période (raccourci vers `carryOver.netOtherSinceStart`).
    var autoCarryOverNetOtherSinceStart: Double {
        get { carryOver.netOtherSinceStart }
        set { carryOver.netOtherSinceStart = newValue }
    }

    // MARK: - Cached Structs

    struct PeriodTotalsCache: Equatable { // (#refresh-idempotent) Equatable permet le guard avant réassignation
        var totalIncome: Double = 0
        var totalExpenses: Double = 0
        var savingsThisPeriod: Double = 0
        var salaryAmountThisPeriod: Double = 0
        var refundAmountThisPeriod: Double = 0
    }
    var periodTotals = PeriodTotalsCache()

    struct DerivedCaches {
        var currentAccounts: [Account] = []
        var savingsAccounts: [Account] = []
        var hasLinkedAccounts: Bool = false
        var linkedAccountsBalance: Double = 0
        var currentAccountBalance: Double = 0
        var epargneCategoryColor: Color = AppDesign.accent
        var chargesCategoryColor: Color = AppDesign.accent
        var upcomingBalance: Double = 0
        var periodTransactionsPassed: [Transaction] = []
    }
    var derived = DerivedCaches()

    // MARK: - Cache par profil

    /// Snapshot léger des données calculées pour un profil donné.
    /// Permet de restaurer instantanément l'affichage quand on revient sur un profil déjà chargé.
    struct ProfileSnapshot {
        var selectedPeriodOffset: Int
        var periodTransactions: [Transaction]
        var cachedSalaryDates: [Date]
        var recurringChargesPerMonth: Double
        var cachedRecurringRemaining: Double
        var recurringRefundsPerMonth: Double
        var cachedRecurringRefundsRemaining: Double
        var upcomingTransactions: [Transaction]
        var lastSyncDate: Date?
        var manualLivretBalances: [UUID: Double]
        var fetchedBankBalance: Double?
        var pastTransactionKeys: Set<String>
        var recurringChargeKeys: Set<String>
        var periodTotals: PeriodTotalsCache
        var derived: DerivedCaches
        var salaryDay: Int
        var autoCarryOverPeriodStart: Date?
        var autoCarryOverAmount: Double?
        var autoCarryOverDetectedSalaryAtStart: Double
        var autoCarryOverRawBalanceAtComputation: Double
        var autoCarryOverNetOtherSinceStart: Double
        var periodTransactionsTruncated: Bool
        var hasSalaryDetectionFailure: Bool
        /// Figé avec le reste du snapshot (évite un recalcul « solde après charges » au retour swipe inter-profils).
        var projectedBalance: Double
        var displayBalance: Double
    }

    /// Cache des snapshots par profil UUID. Conservé en mémoire tant que l'app tourne.
    private var profileCache: [UUID: ProfileSnapshot] = [:]

    /// ID du profil actuellement affiché (pour savoir quoi sauvegarder).
    var activeProfileId: UUID?

    /// Sauvegarde l'état courant dans le cache pour le profil actif.
    func saveCurrentSnapshot() {
        guard let pid = activeProfileId else { return }
        profileCache[pid] = ProfileSnapshot(
            selectedPeriodOffset: selectedPeriodOffset,
            periodTransactions: periodTransactions,
            cachedSalaryDates: cachedSalaryDates,
            recurringChargesPerMonth: recurringChargesPerMonth,
            cachedRecurringRemaining: cachedRecurringRemaining,
            recurringRefundsPerMonth: recurringRefundsPerMonth,
            cachedRecurringRefundsRemaining: cachedRecurringRefundsRemaining,
            upcomingTransactions: upcomingTransactions,
            lastSyncDate: lastSyncDate,
            manualLivretBalances: manualLivretBalances,
            fetchedBankBalance: fetchedBankBalance,
            pastTransactionKeys: pastTransactionKeys,
            recurringChargeKeys: recurringChargeKeys,
            periodTotals: periodTotals,
            derived: derived,
            salaryDay: salaryDay,
            autoCarryOverPeriodStart: autoCarryOverPeriodStart,
            autoCarryOverAmount: autoCarryOverAmount,
            autoCarryOverDetectedSalaryAtStart: autoCarryOverDetectedSalaryAtStart,
            autoCarryOverRawBalanceAtComputation: autoCarryOverRawBalanceAtComputation,
            autoCarryOverNetOtherSinceStart: autoCarryOverNetOtherSinceStart,
            periodTransactionsTruncated: periodTransactionsTruncated,
            hasSalaryDetectionFailure: hasSalaryDetectionFailure,
            projectedBalance: projectedBalance,
            displayBalance: displayBalance
        )
    }

    /// Restaure le dernier solde API depuis UserDefaults (persiste entre relances).
    /// Quand une date de cache existe, **remplace** toujours la valeur en mémoire (snapshot inclus) :
    /// le snapshot peut être plus ancien que le dernier fetch réussi, ce qui provoquait un flash avant `refreshApiBalance`.
    /// À appeler avant tout calcul de projectedBalance, avant même le premier loadPeriodTransactions.
    func restoreCachedApiBalance(profileId: UUID) {
        let cacheKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profileId)
        let cacheDateKey = ProfileStore.defaultsKey("lastApiBalanceForNotificationsDate", profileId: profileId)
        let cached = UserDefaults.standard.double(forKey: cacheKey)
        if UserDefaults.standard.object(forKey: cacheDateKey) != nil {
            if fetchedBankBalance != cached {
                fetchedBankBalance = cached
            }
            return
        }
        guard fetchedBankBalance == nil else { return }
        if cached != 0 {
            fetchedBankBalance = cached
        }
    }

    /// Au retour sur ce dashboard, si le VM reflète **déjà** ce profil (pas un swipe depuis un autre),
    /// évite `restoreSnapshot` qui réassignerait toutes les propriétés `@Observable` → pic de layout inutile.
    /// L’appelant doit d’abord vérifier que `activeProfileId` était déjà ce `profileId` *avant* de l’assigner.
    @discardableResult
    func prepareWarmAppearanceIfAlreadyReady(profileId: UUID) -> Bool {
        guard activeProfileId == profileId,
              initialSyncDone,
              dashboardContentVisible,
              profileCache[profileId] != nil else { return false }
        if selectedPeriodOffset > maxHistoryOffset {
            selectedPeriodOffset = maxHistoryOffset
        }
        return true
    }

    /// Restaure le snapshot d'un profil. Retourne true si un cache existait.
    /// - Parameter deferBalanceRecalculation: si true, reporte le recalcul solde / à venir après `Task.yield()`
    ///   pour ne pas l’exécuter pendant l’animation du `TabView` profils — compléter avec `finalizeDeferredSnapshotBalanceRecalculation`.
    @discardableResult
    func restoreSnapshot(for profileId: UUID, deferBalanceRecalculation: Bool = false) -> Bool {
        activeProfileId = profileId
        guard let snap = profileCache[profileId] else { return false }
        selectedPeriodOffset = snap.selectedPeriodOffset
        periodTransactions = snap.periodTransactions
        cachedSalaryDates = snap.cachedSalaryDates
        recurringChargesPerMonth = snap.recurringChargesPerMonth
        cachedRecurringRemaining = snap.cachedRecurringRemaining
        recurringRefundsPerMonth = snap.recurringRefundsPerMonth
        cachedRecurringRefundsRemaining = snap.cachedRecurringRefundsRemaining
        upcomingTransactions = snap.upcomingTransactions
        lastSyncDate = snap.lastSyncDate
        manualLivretBalances = snap.manualLivretBalances
        fetchedBankBalance = snap.fetchedBankBalance
        pastTransactionKeys = snap.pastTransactionKeys
        recurringChargeKeys = snap.recurringChargeKeys
        periodTotals = snap.periodTotals
        derived = snap.derived
        salaryDay = snap.salaryDay
        autoCarryOverPeriodStart = snap.autoCarryOverPeriodStart
        autoCarryOverAmount = snap.autoCarryOverAmount
        autoCarryOverDetectedSalaryAtStart = snap.autoCarryOverDetectedSalaryAtStart
        autoCarryOverRawBalanceAtComputation = snap.autoCarryOverRawBalanceAtComputation
        autoCarryOverNetOtherSinceStart = snap.autoCarryOverNetOtherSinceStart
        periodTransactionsTruncated = snap.periodTransactionsTruncated
        hasSalaryDetectionFailure = snap.hasSalaryDetectionFailure
        projectedBalance = snap.projectedBalance
        displayBalance = snap.displayBalance
        initialSyncDone = true
        dashboardContentVisible = true
        if deferBalanceRecalculation {
            return true
        }
        applySnapshotBalanceRecalculation(profileId: profileId)
        return true
    }

    /// Suite de `restoreSnapshot(deferBalanceRecalculation: true)` : à invoquer après au moins un `await Task.yield()`.
    func finalizeDeferredSnapshotBalanceRecalculation(profileId: UUID) {
        guard activeProfileId == profileId else { return }
        applySnapshotBalanceRecalculation(profileId: profileId)
    }

    /// Reprend le dernier solde enregistré (tâche de fond, notifications) s'il est plus récent que celui affiché.
    func adoptPersistedApiBalance(profileId: UUID) {
        guard KeychainHelper.loadEBSessionId(profileId: profileId.uuidString) != nil else { return }
        let previous = fetchedBankBalance
        restoreCachedApiBalance(profileId: profileId)
        guard fetchedBankBalance != previous else { return }
        refreshUpcomingBalanceCache()
        updateDisplayBalance()
    }

    private func applySnapshotBalanceRecalculation(profileId: UUID) {
        restoreCachedApiBalance(profileId: profileId)
        // Recalcule upcomingBalance : le snapshot a été figé avec un autre fetchedBankBalance possible.
        refreshUpcomingBalanceCache()
        updateProjectedBalance()
        updateDisplayBalance()
    }

    // MARK: - Init

    deinit {
        MainActor.assumeIsolated {
            sceneLifecycleRefreshTask?.cancel()
            onAppearAutoSyncTask?.cancel()
        }
    }

    // MARK: - Computed Properties

    /// True si des dates ont été détectées sur le profil source (Perso si joint ancré), via `refreshSalaryDates`.
    var useSalaryDates: Bool {
        !cachedSalaryDates.isEmpty
    }

    var maxHistoryOffset: Int {
        DashboardPeriodManager.maxHistoryOffset(
            useSalaryDates: useSalaryDates,
            selectedPeriodOffset: selectedPeriodOffset,
            cachedSalaryDates: cachedSalaryDates
        )
    }

    var selectedPeriodStart: Date {
        DashboardPeriodManager.selectedPeriodStart(
            useSalaryDates: useSalaryDates,
            selectedPeriodOffset: selectedPeriodOffset,
            cachedSalaryDates: cachedSalaryDates,
            salaryDay: salaryDay
        )
    }

    var selectedPeriodEnd: Date {
        DashboardPeriodManager.selectedPeriodEnd(
            useSalaryDates: useSalaryDates,
            selectedPeriodOffset: selectedPeriodOffset,
            selectedPeriodStart: selectedPeriodStart,
            cachedSalaryDates: cachedSalaryDates,
            salaryDay: salaryDay
        )
    }

    var periodDurationInMonths: Double {
        DashboardPeriodManager.periodDurationInMonths(
            periodStart: selectedPeriodStart,
            periodEnd: selectedPeriodEnd
        )
    }

    var periodTransactionsPassed: [Transaction] { derived.periodTransactionsPassed }

    var totalIncome: Double { periodTotals.totalIncome }
    var totalExpenses: Double { periodTotals.totalExpenses }
    var balance: Double { periodTotals.totalIncome - periodTotals.totalExpenses }
    var savingsThisPeriod: Double { periodTotals.savingsThisPeriod }
    var salaryAmountThisPeriod: Double { periodTotals.salaryAmountThisPeriod }
    var refundAmountThisPeriod: Double { periodTotals.refundAmountThisPeriod }

    var isCurrentPeriod: Bool { selectedPeriodOffset == 0 }
    var estimatedCurrentAvailableIncludingCarryOver: Double? {
        guard let carry = autoCarryOverAmount else { return nil }
        return carry + balance
    }

    // MARK: - Budget par jour

    var nextSalaryDate: Date {
        SalaryDetection.expectedNextSalary(dates: cachedSalaryDates, salaryDay: salaryDay)
    }

    /// `nil` hors de la période en cours.
    var dailyBudget: DailyBudget? {
        guard isCurrentPeriod else { return nil }
        return DailyBudget(available: projectedBalance, nextSalary: nextSalaryDate)
    }

    var recurringRemainingInPeriod: Double { cachedRecurringRemaining }
    var hasRemainingRecurringCharges: Bool { recurringRemainingInPeriod > 0.01 }
    var recurringRefundsRemainingInPeriod: Double { cachedRecurringRefundsRemaining }

    /// True s'il reste des charges à payer ou des remboursements à recevoir sur la période :
    /// la carte « Solde après charges » n'a de sens que dans ce cas.
    var hasProjectedBalanceAdjustments: Bool {
        (recurringChargesPerMonth > 0.01 && hasRemainingRecurringCharges)
            || recurringRefundsRemainingInPeriod > 0.01
    }

    /// Recalcule projectedBalance et l'assigne uniquement si la valeur change.
    /// Guard indispensable : @Observable notifie SwiftUI même pour une réassignation identique,
    /// ce qui déclencherait l'animation de BalanceCardView pour rien.
    func updateProjectedBalance() {
        // Période courante : `upcomingBalance` = solde bancaire + ajustement PDNG/OTHR (identique au solde seul si aucune op. à venir).
        let baseBalance: Double = isCurrentPeriod ? upcomingBalance : bankBalanceForProjected
        // Les remboursements récurrents attendus compensent les charges restantes.
        let newValue = ((baseBalance - recurringRemainingInPeriod + recurringRefundsRemainingInPeriod) * 100).rounded() / 100
        if newValue != projectedBalance { projectedBalance = newValue }
    }

    /// Recalcule displayBalance et l'assigne uniquement si la valeur change.
    /// Guard indispensable : @Observable notifie SwiftUI même pour une réassignation identique,
    /// ce qui déclencherait l'animation de BalanceCardView pour rien.
    func updateDisplayBalance() {
        let newValue: Double
        let hasEBForThisProfile =
            activeProfileId.map { KeychainHelper.loadEBSessionId(profileId: $0.uuidString) != nil } ?? false
        if !isCurrentPeriod {
            newValue = balance
        } else if hasEBForThisProfile {
            newValue = fetchedBankBalance ?? linkedAccountsBalance
        } else if hasLinkedAccounts {
            newValue = linkedAccountsBalance
        } else {
            newValue = currentAccountBalance
        }
        if newValue != displayBalance {
            displayBalance = newValue
        }
    }

    var upcomingOnCurrentAccount: [Transaction] {
        let currentIds = Set(derived.currentAccounts.map(\.id))
        return upcomingTransactions.filter { tx in
            guard let acc = tx.account else { return false }
            return currentIds.contains(acc.id)
        }
    }

    func upcomingLabelKey(for transaction: Transaction) -> String {
        Self.normalizedLabelKey(for: transaction.listDisplayTitle)
    }

    /// Session bancaire de **ce** profil (toutes les pages d'accueil vivent en même temps : ne pas lire le profil actif).
    private var hasBankSession: Bool {
        guard let pid = activeProfileId else { return services.banking.hasSession }
        return KeychainHelper.loadEBSessionId(profileId: pid.uuidString) != nil
    }

    var displayedBankBalanceForCalculations: Double {
        if hasBankSession, let api = fetchedBankBalance { return api }
        if hasLinkedAccounts { return linkedAccountsBalance }
        return currentAccountBalance
    }

    /// Même base que `displayedBankBalanceForCalculations` : le « solde après charges » doit suivre
    /// le même solde bancaire que la carte (API → comptes liés → courants), pas seulement `currentAccountBalance`
    /// (qui mélange manuel + lié quand l’API n’est pas encore là).
    var bankBalanceForProjected: Double { displayedBankBalanceForCalculations }

    var upcomingBalance: Double { derived.upcomingBalance }

    var recentTransactions: [Transaction] { Array(periodTransactionsPassed.prefix(3)) }

    var epargneCategoryColor: Color { derived.epargneCategoryColor }
    var chargesCategoryColor: Color { derived.chargesCategoryColor }
    var savingsAccounts: [Account] { derived.savingsAccounts }

    var totalEpargne: Double {
        savingsAccounts.reduce(0) { acc, account in
            let isManual = (account.finaryAccountId ?? "").isEmpty && account.isSavings
            let bal = isManual ? (manualLivretBalances[account.id] ?? account.balance) : account.balance
            return acc + bal
        }
    }

    var currentAccounts: [Account] { derived.currentAccounts }
    var currentAccountBalance: Double { derived.currentAccountBalance }

    var apiBankBalance: Double {
        derived.currentAccounts
            .filter { ($0.finaryAccountId ?? "").isEmpty == false }
            .reduce(0) { $0 + $1.balance }
    }

    var linkedAccountsBalance: Double { derived.linkedAccountsBalance }
    var hasLinkedAccounts: Bool { derived.hasLinkedAccounts }

    var balanceLabel: String {
        isCurrentPeriod ? "SOLDE BANCAIRE" : "SOLDE DE LA PÉRIODE"
    }

    var periodLabel: String {
        useSalaryDates
            ? Date.livingMonthLabel(periodStart: selectedPeriodStart, periodEndExclusive: selectedPeriodEnd)
            : selectedPeriodStart.salaryPeriodLabel(salaryDay: salaryDay)
    }

    // MARK: - Data Loading

    func refreshSalaryDates(context: ModelContext, salaryDay: Int, defaultsProfileId: UUID) {
        let newDates = refreshSalaryDatesCache(context: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
        if newDates != cachedSalaryDates { cachedSalaryDates = newDates } // (#refresh-idempotent)
        hasSalaryDetectionFailure = cachedSalaryDates.isEmpty
        lastSalaryDatesSignature = salaryDatesSignature(context: context, salaryDay: salaryDay)
    }

    /// Recalcule les dates de salaire seulement si des opérations ont été ajoutées/supprimées ou si le jour a changé
    /// (ex. salaire importé par la tâche de fond → la période doit basculer sans pull-to-refresh).
    func refreshSalaryDatesIfNeeded(context: ModelContext, salaryDay: Int, defaultsProfileId: UUID) {
        guard salaryDatesSignature(context: context, salaryDay: salaryDay) != lastSalaryDatesSignature else { return }
        refreshSalaryDates(context: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
    }

    private func salaryDatesSignature(context: ModelContext, salaryDay: Int) -> Int {
        var hasher = Hasher()
        hasher.combine((try? context.fetchCount(FetchDescriptor<Transaction>())) ?? 0)
        hasher.combine(Calendar.current.startOfDay(for: Date()))
        hasher.combine(salaryDay)
        return hasher.finalize()
    }

    /// Empreinte de tout ce qui influe sur les charges restantes : une opération passée de « en attente » à
    /// « comptabilisée », un import en tâche de fond ou un changement de période la modifient, même sans « nouvelle » opération.
    private func recurringDataSignature(context: ModelContext, currentAccountIds: Set<UUID>) -> Int {
        var hasher = Hasher()
        hasher.combine(activeProfileId)
        hasher.combine(selectedPeriodStart)
        hasher.combine(selectedPeriodEnd)
        hasher.combine(Calendar.current.startOfDay(for: Date()))
        hasher.combine(currentAccountIds)
        hasher.combine((try? context.fetchCount(FetchDescriptor<Transaction>())) ?? 0)
        for tx in periodTransactions {
            hasher.combine(tx.id)
            hasher.combine(tx.amount)
            hasher.combine(tx.date)
            hasher.combine(tx.bankTransactionStatus)
            hasher.combine(tx.isHidden)
            hasher.combine(tx.isRecurrent)
            hasher.combine(tx.merchant)
        }
        return hasher.finalize()
    }

    /// Vrai si une opération affichée vient d'être supprimée : l'accueil doit alors être rechargé sans attendre.
    var holdsDeletedTransactions: Bool {
        (periodTransactions + upcomingTransactions).contains { $0.isDeleted || $0.modelContext == nil }
    }

    func loadPeriodTransactions(context: ModelContext, accounts: [Account], categories: [Category], defaultsProfileId: UUID, hadNewTransactions: Bool = true) {
        periodTransactions = fetchPeriodTransactions(context: context, start: selectedPeriodStart, end: selectedPeriodEnd)

        // `hadNewTransactions == false` ne suffit pas pour réutiliser les calculs : une charge peut être passée en
        // « comptabilisée » ou avoir été importée en tâche de fond. On ne les saute que si l'empreinte des données
        // est strictement identique.
        let signature = recurringDataSignature(
            context: context,
            currentAccountIds: Set(accounts.filter { !$0.isHidden && !$0.isSavings }.map(\.id))
        )
        let dataChanged = hadNewTransactions || signature != lastRecurringSignature

        if dataChanged {
            services.banking.syncManualLivretCredits(modelContext: context)
        }

        var bal: [UUID: Double] = [:]
        for acc in derived.savingsAccounts where (acc.finaryAccountId ?? "").isEmpty && acc.isSavings {
            bal[acc.id] = services.banking.computedBalanceForManualLivret(account: acc, modelContext: context)
        }
        manualLivretBalances = bal
        updateDashboardTotalsCache()

        refreshDerivedCaches(accounts: accounts, categories: categories, context: context)

        if dataChanged {
            // Recalcul complet : récurrences (lourd, 5000 tx) + upcoming PDNG/OTHR.
            loadRecurringCachesAndPastKeys(context: context)
            lastRecurringSignature = signature
        } else {
            // Rien n'a changé : on rafraîchit seulement les PDNG/OTHR (léger).
            refreshUpcomingKeys(context: context)
        }
        refreshCarryOver(context: context, defaultsProfileId: defaultsProfileId, force: hadNewTransactions)
    }

    /// Nombre de périodes passées recalculées pour « Reliquat par mois » (plage max des statistiques).
    private static let carryOverHistoryPeriods = 12

    /// Recalcule le reliquat avec le solde actuel.
    /// Appelé au chargement de la période et après chaque mise à jour du solde depuis la banque.
    /// - Parameters:
    ///   - force: recalcule même si ni le solde ni les opérations n'ont changé (édition d'une opération passée).
    ///   - includeHistory: aussi les 11 périodes passées de « Reliquat par mois » (Statistiques) : lit jusqu'à un an d'opérations.
    func refreshCarryOver(
        context: ModelContext, defaultsProfileId: UUID, force: Bool = false, includeHistory: Bool = false
    ) {
        guard let pid = activeProfileId, isCurrentPeriod || includeHistory else { return }

        var hasher = Hasher()
        hasher.combine(recurringDataSignature(
            context: context,
            currentAccountIds: Set(derived.currentAccounts.map(\.id))
        ))
        hasher.combine(displayedBankBalanceForCalculations)
        hasher.combine(cachedSalaryDates)
        hasher.combine(defaultsProfileId)
        let signature = hasher.finalize()
        guard force || includeHistory || signature != lastCarryOverSignature else { return }
        if isCurrentPeriod { lastCarryOverSignature = signature }

        let historyOffsets = includeHistory ? Array(1..<Self.carryOverHistoryPeriods) : []
        let recentStarts = historyOffsets.map { offset in
            DashboardPeriodManager.selectedPeriodStart(
                useSalaryDates: useSalaryDates,
                selectedPeriodOffset: offset,
                cachedSalaryDates: cachedSalaryDates,
                salaryDay: salaryDay
            )
        }
        carryOver.refresh(
            context: context,
            defaultsProfileId: defaultsProfileId,
            profileId: pid,
            isCurrentPeriod: isCurrentPeriod,
            selectedPeriodStart: selectedPeriodStart,
            recentPeriodStarts: recentStarts,
            currentBalance: displayedBankBalanceForCalculations,
            currentAccounts: derived.currentAccounts
        )
    }


    func updateDashboardTotalsCache() {
        let totals = computeTotals(
            periodTransactions: periodTransactions,
            periodStart: selectedPeriodStart,
            periodEnd: selectedPeriodEnd
        )
        let newCache = PeriodTotalsCache(
            totalIncome: totals.totalIncome,
            totalExpenses: totals.totalExpenses,
            savingsThisPeriod: totals.savingsThisPeriod,
            salaryAmountThisPeriod: totals.salaryAmountThisPeriod,
            refundAmountThisPeriod: totals.refundAmountThisPeriod
        )
        guard newCache != periodTotals else { return } // (#refresh-idempotent) évite d'invalider les vues si rien n'a changé
        periodTotals = newCache
        updateDisplayBalance()

        // Cache léger pour Siri/AppIntents (lecture instantanée sans fetch SwiftData).
        if let pid = activeProfileId {
            ProfilePreferencesStore.store(for: pid).setLastPeriodExpenses(periodTotals.totalExpenses)
        }
    }

    func refreshDerivedCaches(accounts: [Account], categories: [Category], context: ModelContext) {
        let currentFiltered = accounts.filter { !$0.isHidden && !$0.isSavings }
        let savingsFiltered = accounts.filter { $0.showInEpargneSection && !$0.isHidden && ($0.finaryAccountId == nil || $0.isSavings) }
        let linked = accounts.filter { !$0.isHidden && ($0.finaryAccountId ?? "").isEmpty == false }
        derived.currentAccounts = currentFiltered
        derived.savingsAccounts = savingsFiltered
        derived.hasLinkedAccounts = !linked.isEmpty
        derived.linkedAccountsBalance = linked.reduce(0) { $0 + $1.balance }
        derived.currentAccountBalance = currentFiltered.reduce(0) { $0 + $1.balance }

        let (epargneColor, chargesColor) = Self.resolveCategoryColors(categories)
        derived.epargneCategoryColor = epargneColor
        derived.chargesCategoryColor = chargesColor

        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        // Les transactions EB en statut PDNG/OTHR ("à venir côté banque") ne doivent pas alimenter
        // les listes / totaux "passés" même si leur "date (app)" est avant demain.
        derived.periodTransactionsPassed = periodTransactions.filter { tx in
            tx.date < tomorrow && !tx.isPendingBankBooking
        }

        updateDisplayBalance()
        refreshUpcomingBalanceCache()
    }

    /// Met à jour uniquement les couleurs dérivées à partir des catégories.
    /// Utilisé pour rafraîchir instantanément l'UI quand l'utilisateur change la couleur d'une catégorie en réglages.
    func refreshCategoryColors(categories: [Category]) {
        let (ep, ch) = Self.resolveCategoryColors(categories)
        derived.epargneCategoryColor = ep
        derived.chargesCategoryColor = ch
    }

    /// Résout les couleurs des catégories épargne et charges en un seul scan.
    private static func resolveCategoryColors(_ categories: [Category]) -> (epargne: Color, charges: Color) {
        var epargneColor: Color?
        var chargesColor: Color?
        for cat in categories {
            let lower = cat.name.lowercased()
            if epargneColor == nil && (lower.contains("pargne") || lower.contains("livret")) { epargneColor = cat.color }
            if chargesColor == nil && (lower.contains("abonn") || lower.contains("charge") || lower.contains("facture")) { chargesColor = cat.color }
            if epargneColor != nil && chargesColor != nil { break }
        }
        return (epargneColor ?? AppDesign.accent, chargesColor ?? AppDesign.accent)
    }

    func refreshUpcomingBalanceCache() {
        let currentIds = Set(derived.currentAccounts.map(\.id))
        // upcomingTransactions est déjà pré-filtré par fetchUpcomingAndPastKeys :
        // les PDNG/OTHR ayant un équivalent BOOK sont exclus en amont via hasBookedEquivalent + allPastKeys.
        // On filtre uniquement sur le compte courant ici.
        let upcomingOnCurrent = upcomingTransactions.filter { tx in
            guard let acc = tx.account else { return true }
            return currentIds.contains(acc.id)
        }
        let futureIncome = upcomingOnCurrent.filter { $0.type == .income }.reduce(0) { $0 + $1.amount }
        let futureExpenses = upcomingOnCurrent.filter { $0.type == .expense }.reduce(0) { $0 + $1.amount }
        let newUpcoming = ((displayedBankBalanceForCalculations + futureIncome - futureExpenses) * 100).rounded() / 100
        if newUpcoming != derived.upcomingBalance { derived.upcomingBalance = newUpcoming } // (#refresh-idempotent)
        updateProjectedBalance()
    }

    /// Rafraîchit uniquement les transactions à venir (PDNG/OTHR) et le solde upcomingBalance.
    /// Léger : pas de fetch 5000 tx. Appelé systématiquement pour garder upcomingTransactions à jour.
    func refreshUpcomingKeys(context: ModelContext) {
        let currentIds = Set(derived.currentAccounts.map(\.id))
        let result = fetchUpcomingAndPastKeys(context: context, currentAccountIds: currentIds)
        pastTransactionKeys = result.pastKeys
        upcomingTransactions = result.upcoming
        refreshUpcomingBalanceCache()
    }

    func loadRecurringCachesAndPastKeys(context: ModelContext) {
        let currentIds = Set(derived.currentAccounts.map(\.id))
        let data = computeRecurringData(
            context: context,
            currentAccountIds: currentIds,
            periodStart: selectedPeriodStart,
            periodEnd: selectedPeriodEnd
        )
        if data.chargesPerMonth != recurringChargesPerMonth { recurringChargesPerMonth = data.chargesPerMonth } // (#refresh-idempotent)
        if data.remaining != cachedRecurringRemaining { cachedRecurringRemaining = data.remaining } // (#refresh-idempotent)
        if data.chargeKeys != recurringChargeKeys { recurringChargeKeys = data.chargeKeys } // (#refresh-idempotent)
        if data.refundsPerMonth != recurringRefundsPerMonth { recurringRefundsPerMonth = data.refundsPerMonth } // (#refresh-idempotent)
        if data.refundsRemaining != cachedRecurringRefundsRemaining { cachedRecurringRefundsRemaining = data.refundsRemaining } // (#refresh-idempotent)

        refreshUpcomingKeys(context: context)
    }

    func resetAllData() {
        cancelAllLifecycleTasks()
        periodTransactions = []
        cachedSalaryDates = []
        recurringChargesPerMonth = 0
        cachedRecurringRemaining = 0
        recurringRefundsPerMonth = 0
        cachedRecurringRefundsRemaining = 0
        recurringChargeKeys = []
        upcomingTransactions = []
        fetchedBankBalance = nil
        pastTransactionKeys = []
        periodTotals = PeriodTotalsCache()
        derived = DerivedCaches()
        carryOver.reset()
        lastRecurringSignature = nil
        lastCarryOverSignature = nil
        lastSalaryDatesSignature = nil
        if let pid = activeProfileId {
            DashboardCarryOverStore.clearPersisted(for: pid)
        }
        initialSyncDone = false
        dashboardContentVisible = false
        displayBalance = 0
        isPostRestoreProjectedRecalcRunning = false
    }

    // MARK: - Salary Dates

    func refreshSalaryDatesCache(context: ModelContext, salaryDay: Int, defaultsProfileId: UUID) -> [Date] {
        SalaryDetection.monthPeriodStartDates(from: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
    }

    // MARK: - Period Transactions

    func fetchPeriodTransactions(context: ModelContext, start: Date, end: Date) -> [Transaction] {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = FetchLimits.periodTransactions
        let results = (try? context.fetch(descriptor)) ?? []
        // Signaler à la vue si la limite est atteinte (totaux potentiellement sous-estimés)
        periodTransactionsTruncated = results.count >= FetchLimits.periodTransactions
        return results
    }

    // MARK: - Dashboard Totals

    func computeTotals(
        periodTransactions: [Transaction],
        periodStart: Date,
        periodEnd: Date
    ) -> DashboardTotals {
        DashboardTotalsEngine.compute(
            periodTransactions: periodTransactions,
            periodStart: periodStart,
            periodEnd: periodEnd
        )
    }

    // MARK: - Recurring Charges

    func computeRecurringData(
        context: ModelContext,
        currentAccountIds: Set<UUID>,
        periodStart: Date,
        periodEnd: Date
    ) -> RecurringData {
        let twoYearsAgo = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= twoYearsAgo && !t.isHidden
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 5000
        let all = (try? context.fetch(descriptor)) ?? []

        return DashboardRecurringEngine.compute(
            allTransactions: all,
            currentAccountIds: currentAccountIds,
            periodStart: periodStart,
            periodEnd: periodEnd,
            profileId: activeProfileId
        )
    }

    // MARK: - Upcoming Transactions + Past Keys
    // UpcomingAndPastKeysResult est défini dans DashboardUpcomingEngine.swift (type top-level).

    /// Délègue le calcul des transactions à venir et des clés passées à `DashboardUpcomingEngine`.
    func fetchUpcomingAndPastKeys(context: ModelContext, currentAccountIds: Set<UUID>) -> UpcomingAndPastKeysResult {
        let result = DashboardUpcomingEngine.compute(
            context: context,
            currentAccountIds: currentAccountIds,
            profileId: activeProfileId
        )
        upcomingDebugInfoText = result.debugInfoText
        return result
    }
}

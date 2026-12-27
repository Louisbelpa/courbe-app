import SwiftUI
import SwiftData

// MARK: - Élément de charge (dépense récurrente dédupliquée par libellé + montant + fréquence)
struct ChargeItem: Identifiable, Hashable {
    let id: UUID
    let merchant: String
    let amount: Double
    let frequency: RecurrenceFrequency
    let category: Category?
    let monthlyEquivalent: Double
    /// Premier de la série (pour ouvrir le détail et mettre à jour le diviseur).
    let representativeTransactionId: UUID
    /// Remboursement récurrent (revenu) plutôt que charge : vient en déduction des charges.
    var isRefund: Bool = false
    /// Remboursement à montant variable : `amount` est une estimation (moyenne des derniers virements).
    var isVariableAmount: Bool = false
    /// Remboursement prévu saisi à la main (`PlannedRefundStore`) : pas de transaction d'origine.
    var isPlanned: Bool = false
    /// Remboursement prévu attendu une seule fois.
    var isOneShot: Bool = false
    /// Dernière échéance de la série (nil = sans fin).
    var endDate: Date?

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    static func == (lhs: ChargeItem, rhs: ChargeItem) -> Bool { lhs.id == rhs.id }

    /// Marchand pour affichage en liste (première partie avant « · »).
    var listDisplayMerchant: String {
        merchant.components(separatedBy: " · ").first?.trimmingCharacters(in: .whitespaces) ?? merchant
    }
}

struct ChargesView: View {
    /// Thème d’accent du profil affiché (cohérent avec le dashboard / pager).
    var accentTheme: AccentTheme = ThemeStore.current
    /// Écran « Charges » de l'affichage en courbe : mêmes calculs, présentation dans `curveContent`.
    var isCurve = false

    @Environment(\.modelContext) private var modelContext
    @Environment(AppEventBus.self) private var appEventBus
    /// Séries reconstituées (dates de la dernière et de la prochaine échéance), pour la courbe.
    @State private var series: [RecurringSeries] = []
    @State private var nextSalary: Date?
    /// Faux tant que les changements de prix ne sont pas connus : la liste montrerait d'anciens montants.
    @State private var arePricesLoaded = false
    @Environment(\.scenePhase) private var scenePhase
    /// Jour choisi sur la courbe (nil : aujourd'hui).
    @State private var chosenDay: Int?
    /// Snapshot local des transactions, chargé manuellement pour éviter les recalculs coûteux (et les glitches) à chaque retour de l'app au premier plan.
    @State private var allTransactions: [Transaction] = []
    /// Bornes de la période chargées avec le snapshot.
    @State private var loadedPeriod: (start: Date, end: Date)?
    /// Charges dont le prix a changé (même calcul que l'accueil), lues hors du thread principal.
    @State private var prices = RecurringPrices()
    /// Cache des charges calculées à partir du snapshot.
    @State private var chargeItemsCache: [ChargeItem] = []
    /// Cache des identifiants de charges déjà payées sur la période courante.
    @State private var paidChargeIdsCache: Set<UUID> = []
    /// Cache des identifiants de charges ayant une PDNG/OTHR correspondante (en attente de règlement).
    @State private var pendingChargeIdsCache: Set<UUID> = []
    /// Remboursements récurrents (mutuelle, participation employeur…) dédupliqués comme les charges.
    @State private var refundItemsCache: [ChargeItem] = []
    /// Remboursements déjà reçus sur la période courante.
    @State private var receivedRefundIdsCache: Set<UUID> = []
    /// Remboursements avec une PDNG/OTHR correspondante (en cours de crédit).
    @State private var pendingRefundIdsCache: Set<UUID> = []
    /// Séries dont la dernière échéance est passée (section « Terminées », pour pouvoir annuler la fin).
    @State private var endedChargeItemsCache: [ChargeItem] = []
    @State private var endedRefundItemsCache: [ChargeItem] = []
    @Environment(ProfileManager.self) private var profileManager
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }
    /// Affichage différé pour éviter le glitch au push : le contenu apparaît en fondu après la transition.
    @State private var contentVisible = false
    /// Évite de rejouer le skeleton au retour du verrouillage (lag).
    @State private var chargesViewHasAppeared = false
    @State private var transactionToShow: Transaction?
    /// Onglet affiché (Charges / Remboursements) — le sélecteur n'apparaît que s'il existe un remboursement.
    @State private var selectedTab: ChargesTab = .charges
    /// Charge dont on ouvre le détail (chevron) — navigation programmatique pour éviter le double chevron sur iOS < 17.
    @State private var chargeDetailItem: ChargeItem?
    /// Éditeur de remboursement prévu (nouveau ou existant).
    @State private var plannedRefundEditor: PlannedRefundEditorTarget?
    /// Charges marquées manuellement comme « déjà passées » pour la période en cours.
    @State private var manualPaidChargeIdsThisPeriod: Set<UUID> = []
    /// Charges marquées manuellement comme « pas encore passées » (décochées) pour la période en cours — prime sur la détection auto.
    @State private var manualUnpaidChargeIdsThisPeriod: Set<UUID> = []
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    /// Dépenses récurrentes non masquées (données pilotées par SwiftData, pas de chargement manuel = pas de glitch).
    private var recurringExpenses: [Transaction] {
        allTransactions.filter { $0.type == .expense && $0.isRecurrent && !$0.isHidden }
    }

    /// Barre de progression tricolore : réglé (vert) · en attente (orange) · reste (gris), avec les montants.
    private func progressBar(
        total: Double,
        done: Double,
        pending: Double,
        rest: Double,
        labels: (done: String, pending: String, rest: String)
    ) -> some View {
        let paidFrac   = total > 0 ? min(done / total, 1) : 0
        let pendFrac   = total > 0 ? min(pending / total, 1 - paidFrac) : 0
        let restFrac   = max(0, 1 - paidFrac - pendFrac)

        return VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if paidFrac > 0 {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.emerald)
                            .frame(width: geo.size.width * paidFrac)
                    }
                    if pendFrac > 0 {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.orange)
                            .frame(width: geo.size.width * pendFrac)
                    }
                    if restFrac > 0 {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.expense.opacity(0.4))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 8)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius))

            HStack(alignment: .top, spacing: 12) {
                legendItem(labels.done, amount: done, color: AppDesign.emerald)
                legendItem(labels.pending, amount: pending, color: AppDesign.orange)
                legendItem(labels.rest, amount: rest, color: AppDesign.expense)
            }
        }
    }

    private func legendItem(_ label: String, amount: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Text(amount > 0 ? amount.currencyFormatted : "—")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppDesign.titleColor)
                .blur(radius: maskAmounts ? 12 : 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Charges uniques (une entrée par combinaison marchand + montant + fréquence).
    private var chargeItems: [ChargeItem] {
        chargeItemsCache
    }

    private var totalChargesPerMonth: Double {
        chargeItems.reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Montant mensuel des charges déjà passées (auto ou manuel) sur la période.
    private var alreadyPaidChargesPerMonth: Double {
        chargeItems
            .filter { effectivePaidChargeIdsThisPeriod.contains($0.id) }
            .reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Montant mensuel des charges avec une PDNG/OTHR en attente (pas encore débitées).
    private var pendingChargesAmount: Double {
        chargeItems
            .filter { pendingChargeIdsThisPeriod.contains($0.id) }
            .reduce(0) { $0 + $1.monthlyEquivalent }
    }

    private var totalRefundsPerMonth: Double {
        refundItemsCache.reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Remboursements pas encore reçus ni en attente (PDNG/OTHR déjà dans le solde à venir) — « attendus ».
    private var expectedRefundsAmount: Double {
        refundItemsCache
            .filter { !effectivePaidChargeIdsThisPeriod.contains($0.id) && !pendingChargeIdsThisPeriod.contains($0.id) }
            .reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Remboursements déjà reçus sur la période (auto ou coche manuelle).
    private var receivedRefundsAmount: Double {
        refundItemsCache
            .filter { effectivePaidChargeIdsThisPeriod.contains($0.id) }
            .reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Remboursements avec une PDNG/OTHR en cours de crédit.
    private var pendingRefundsAmount: Double {
        refundItemsCache
            .filter { pendingChargeIdsThisPeriod.contains($0.id) }
            .reduce(0) { $0 + $1.monthlyEquivalent }
    }

    /// Montant mensuel restant à payer (hors PDNG à venir et hors déjà prélevé).
    private var remainingChargesPerMonth: Double {
        max(0, totalChargesPerMonth - alreadyPaidChargesPerMonth - pendingChargesAmount)
    }

    /// Identifiants des charges déjà passées sur la période « salaire à salaire » en cours.
    /// Une charge est considérée comme payée si, sur la période :
    /// - au moins UNE transaction (récurrente ou non) correspond
    /// - même libellé normalisé et même montant.
    private var paidChargeIdsThisPeriod: Set<UUID> {
        paidChargeIdsCache.union(receivedRefundIdsCache)
    }

    /// Union des charges détectées automatiquement comme payées et de celles marquées manuellement, moins celles explicitement décochées.
    private var effectivePaidChargeIdsThisPeriod: Set<UUID> {
        paidChargeIdsThisPeriod.union(manualPaidChargeIdsThisPeriod).subtracting(manualUnpaidChargeIdsThisPeriod)
    }

    /// Charges avec une PDNG/OTHR correspondante mais pas encore considérées comme payées.
    private var pendingChargeIdsThisPeriod: Set<UUID> {
        // Une charge en attente = PDNG matche, pas encore payée (pas dans effectivePaid)
        pendingChargeIdsCache.union(pendingRefundIdsCache).subtracting(effectivePaidChargeIdsThisPeriod)
    }

    /// Période en cours, calculée une fois par chargement (la détection des salaires relit jusqu'à 12 000 opérations).
    private var currentPeriod: (start: Date, end: Date) {
        loadedPeriod ?? computeCurrentPeriod()
    }

    /// Mêmes bornes que l'accueil : salaire détecté → la période reste ouverte jusqu'au salaire suivant, même en retard.
    private func computeCurrentPeriod() -> (start: Date, end: Date) {
        let salaryDates = SalaryDetection.monthPeriodStartDates(
            from: profileManager.modelContextForSalaryPeriodDetection,
            salaryDay: salaryDay,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        if let start = salaryDates.first { return (start, .distantFuture) }
        let start = Date().startOfSalaryPeriod(salaryDay: salaryDay)
        return (start, start.endOfSalaryPeriod(salaryDay: salaryDay))
    }

    /// Clé de stockage UserDefaults pour les charges marquées manuellement sur la période en cours.
    private var manualPaidStorageKey: String {
        let start = currentPeriod.start
        let keyDate = Int(start.timeIntervalSince1970)
        return ProfileStore.defaultsKey("manualPaidCharges_\(keyDate)")
    }

    private var manualUnpaidStorageKey: String {
        let start = currentPeriod.start
        let keyDate = Int(start.timeIntervalSince1970)
        return ProfileStore.defaultsKey("manualUnpaidCharges_\(keyDate)")
    }

    private func loadManualPaidIds() {
        let paidKey = manualPaidStorageKey
        if let stored = UserDefaults.standard.array(forKey: paidKey) as? [String] {
            manualPaidChargeIdsThisPeriod = Set(stored.compactMap { UUID(uuidString: $0) })
        } else {
            manualPaidChargeIdsThisPeriod = []
        }
        let unpaidKey = manualUnpaidStorageKey
        if let stored = UserDefaults.standard.array(forKey: unpaidKey) as? [String] {
            manualUnpaidChargeIdsThisPeriod = Set(stored.compactMap { UUID(uuidString: $0) })
        } else {
            manualUnpaidChargeIdsThisPeriod = []
        }
    }

    private func saveManualPaidIds() {
        let paidKey = manualPaidStorageKey
        UserDefaults.standard.set(Array(manualPaidChargeIdsThisPeriod).map { $0.uuidString }, forKey: paidKey)
        let unpaidKey = manualUnpaidStorageKey
        UserDefaults.standard.set(Array(manualUnpaidChargeIdsThisPeriod).map { $0.uuidString }, forKey: unpaidKey)
    }

    private func toggleManualPaid(for item: ChargeItem) {
        let isCurrentlyPaid = effectivePaidChargeIdsThisPeriod.contains(item.id)
        if isCurrentlyPaid {
            manualPaidChargeIdsThisPeriod.remove(item.id)
            manualUnpaidChargeIdsThisPeriod.insert(item.id)
        } else {
            manualUnpaidChargeIdsThisPeriod.remove(item.id)
            manualPaidChargeIdsThisPeriod.insert(item.id)
        }
        saveManualPaidIds()
        AppEventBus.shared.emitManualChargesChanged()
    }

    /// Une ligne par série (premier de la série = représentant).
    private func makeChargeItems(_ transactions: [Transaction], isRefund: Bool = false) -> [ChargeItem] {
        Dictionary(grouping: transactions) { RecurringChargeMatching.recurringGroupingKey(for: $0) }
            .compactMap { _, txs -> ChargeItem? in
                guard let first = txs.first, let freq = first.recurrenceFrequency else { return nil }
                let changed = isRefund ? nil : prices.changedSeries(for: first)
                return ChargeItem(
                    id: first.id,
                    merchant: first.merchant.isEmpty ? (isRefund ? first.displayTitle : "Sans libellé") : first.merchant,
                    amount: changed.map { $0.amount * Double(max(1, first.recurrenceDivisor ?? 1)) } ?? first.amount,
                    frequency: freq,
                    category: isRefund ? nil : first.category,
                    monthlyEquivalent: isRefund ? first.monthlyEquivalentAmount : prices.monthlyAmount(of: first),
                    representativeTransactionId: first.id,
                    isRefund: isRefund,
                    endDate: RecurrenceEndStore.endDate(for: first)
                )
            }
            .sorted { $0.monthlyEquivalent > $1.monthlyEquivalent }
    }

    /// Recalcule les caches `chargeItemsCache` et `paidChargeIdsCache` à partir du snapshot local.
    private func recomputeChargeCaches() {
        // Période salaire en cours
        let (start, end) = currentPeriod

        // 1) Dépenses récurrentes non masquées (les séries terminées vont dans « Terminées »)
        let allRecurringExpenses = allTransactions.filter { $0.type == .expense && $0.isRecurrent && !$0.isHidden }
        let recurringExpenses = allRecurringExpenses.filter {
            !RecurrenceEndStore.isEnded($0, periodStart: start) && !prices.obsoleteIds.contains($0.id)
        }
        let representatives = Dictionary(grouping: recurringExpenses) { RecurringChargeMatching.recurringGroupingKey(for: $0) }
            .values.compactMap(\.first)
        endedChargeItemsCache = makeChargeItems(allRecurringExpenses.filter { RecurrenceEndStore.isEnded($0, periodStart: start) })

        // 2) Charges uniques (une entrée par combinaison marchand + montant + fréquence)
        chargeItemsCache = makeChargeItems(recurringExpenses)

        // 3) Charges déjà passées — même logique que `DashboardViewModel` (RecurringChargeMatching)
        let paidCandidates = allTransactions.filter { tx in
            guard tx.type == .expense && !tx.isHidden else { return false }
            guard tx.date >= start && tx.date < end else { return false }
            // PDNG/OTHR vont dans pendingCandidates — pas dans paidCandidates
            let isPending = tx.bankTransactionStatus == "PDNG" || tx.bankTransactionStatus == "OTHR"
            return !isPending
        }
        paidChargeIdsCache = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurringExpenses,
            paidCandidates: paidCandidates
        ).union(prices.paidIds(among: representatives, candidates: paidCandidates))

        // Charges avec PDNG/OTHR en attente (même matching que paidRepresentativeIds)
        let pendingCandidates = allTransactions.filter { tx in
            guard tx.type == .expense && !tx.isHidden else { return false }
            let isPending = tx.bankTransactionStatus == "PDNG" || tx.bankTransactionStatus == "OTHR"
            return isPending
        }
        pendingChargeIdsCache = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurringExpenses,
            paidCandidates: pendingCandidates
        ).union(prices.paidIds(among: representatives, candidates: pendingCandidates))

        // 4) Remboursements récurrents — même logique côté revenus (aligné `DashboardRecurringEngine`)
        let allRealRecurringRefunds = allTransactions.filter { $0.isRecurringRefund && !$0.isHidden }
        let realRecurringRefunds = allRealRecurringRefunds.filter { !RecurrenceEndStore.isEnded($0, periodStart: start) }
        let incomeHistory = allTransactions.filter { $0.type == .income && !$0.isHidden }
        let plannedRefunds = PlannedRefundStore.transientRefunds(
            periodStart: start,
            incomeHistory: incomeHistory
        )
        let plannedById = Dictionary(uniqueKeysWithValues: PlannedRefundStore.all().map { ($0.id, $0) })
        let recurringRefunds = realRecurringRefunds + plannedRefunds
        endedRefundItemsCache = makeChargeItems(
            allRealRecurringRefunds.filter { RecurrenceEndStore.isEnded($0, periodStart: start) },
            isRefund: true
        ) + plannedById.values
            .filter { !$0.isOneShot && ($0.endDate.map { $0 < Calendar.current.startOfDay(for: start) } ?? false) }
            .map { planned in
                ChargeItem(
                    id: planned.id,
                    merchant: planned.label,
                    amount: planned.amount,
                    frequency: planned.frequency,
                    category: nil,
                    monthlyEquivalent: Transaction.monthlyEquivalent(of: planned.amount, frequency: planned.frequency, divisor: nil),
                    representativeTransactionId: planned.id,
                    isRefund: true,
                    isPlanned: true,
                    endDate: planned.endDate
                )
            }
        let refundSeries = RecurringChargeMatching.refundSeries(
            recurringRefunds: recurringRefunds,
            incomeHistory: incomeHistory
        )
        let variableReferences = RecurringChargeMatching.variableAmountReferences(for: refundSeries)
        refundItemsCache = refundSeries.compactMap { series -> ChargeItem? in
            let first = series.representative
            guard let freq = first.recurrenceFrequency else { return nil }
            return ChargeItem(
                id: first.id,
                merchant: first.merchant.isEmpty ? first.displayTitle : first.merchant,
                amount: series.expectedAmount,
                frequency: freq,
                category: nil,
                monthlyEquivalent: series.monthlyEquivalent,
                representativeTransactionId: first.id,
                isRefund: true,
                isVariableAmount: series.isVariableAmount,
                isPlanned: plannedById[first.id] != nil,
                isOneShot: plannedById[first.id]?.isOneShot ?? false,
                endDate: plannedById[first.id].map { $0.isOneShot ? nil : $0.endDate } ?? RecurrenceEndStore.endDate(for: first)
            )
        }.sorted { $0.monthlyEquivalent > $1.monthlyEquivalent }

        let receivedCandidates = allTransactions.filter { tx in
            guard tx.type == .income && !tx.isHidden else { return false }
            guard tx.date >= start && tx.date < end else { return false }
            return !tx.isPendingBankBooking
        }
        let individuallyReceived = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurringRefunds,
            paidCandidates: receivedCandidates,
            variableAmountReferences: variableReferences
        )
        receivedRefundIdsCache = individuallyReceived.union(RecurringChargeMatching.combinedReceivedRepresentativeIds(
            series: refundSeries,
            alreadyReceived: individuallyReceived,
            candidates: receivedCandidates
        ))
        let pendingIncomeCandidates = allTransactions.filter { tx in
            tx.type == .income && !tx.isHidden && tx.isPendingBankBooking
        }
        let individuallyPending = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurringRefunds,
            paidCandidates: pendingIncomeCandidates,
            variableAmountReferences: variableReferences
        )
        pendingRefundIdsCache = individuallyPending.union(RecurringChargeMatching.combinedReceivedRepresentativeIds(
            series: refundSeries,
            alreadyReceived: individuallyPending.union(receivedRefundIdsCache),
            candidates: pendingIncomeCandidates
        ))
    }

    /// Recharge le snapshot local : uniquement les dépenses récurrentes + les dépenses de la période (pour la détection « déjà passée »). Limite le volume par rapport à un fetch global.
    private func loadAllTransactionsSnapshot() {
        let (start, end) = computeCurrentPeriod()
        loadedPeriod = (start, end)
        if isCurve {
            nextSalary = SalaryDetection.expectedNextSalary(
                dates: SalaryDetection.monthPeriodStartDates(
                    from: profileManager.modelContextForSalaryPeriodDetection,
                    salaryDay: salaryDay,
                    defaultsProfileId: salaryPeriodDefaultsProfileId
                ),
                salaryDay: salaryDay
            )
        }

        var recurringDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.isRecurrent == true && t.isHidden == false
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        recurringDescriptor.fetchLimit = 2000
        let recurring = ((try? modelContext.fetch(recurringDescriptor)) ?? []).filter { $0.type == .expense || $0.isRecurringRefund }

        var periodDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end && t.isHidden == false
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        periodDescriptor.fetchLimit = 1000
        // Dépenses + revenus : les revenus servent à détecter les remboursements récurrents déjà reçus.
        let period = (try? modelContext.fetch(periodDescriptor)) ?? []

        var pendingDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                !t.isHidden
                && (t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR")
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        pendingDescriptor.fetchLimit = 200
        let pending = (try? modelContext.fetch(pendingDescriptor)) ?? []

        // Revenus des 4 derniers mois : moyenne des remboursements à montant variable.
        let historyStart = Calendar.current.date(byAdding: .month, value: -4, to: start) ?? start
        var incomeHistoryDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= historyStart && t.date < start && t.isHidden == false
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        incomeHistoryDescriptor.fetchLimit = 1500
        let incomeHistory = ((try? modelContext.fetch(incomeHistoryDescriptor)) ?? []).filter { $0.type == .income }

        var seen = Set<UUID>()
        allTransactions = (recurring + period + pending + incomeHistory).filter { seen.insert($0.id).inserted }
        buildTransactionLookup()
        recomputeChargeCaches()
    }

    var body: some View {
        ZStack {
            if isCurve {
                curveContent
            } else if contentVisible {
                listContent
            } else {
                chargesSkeletonView
            }
        }
        .animation(nil, value: contentVisible)
        .onAppear {
            loadAllTransactionsSnapshot()
            loadManualPaidIds()
            if chargesViewHasAppeared {
                contentVisible = true
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    contentVisible = true
                    chargesViewHasAppeared = true
                }
            }
        }
        .task(id: appEventBus.transactionsChangedToken) { await loadPrices() }
        .navigationTitle("Charges")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $chargeDetailItem) { item in
            if isCurve {
                ChargeDetailView(
                    item: item,
                    accentTheme: accentTheme,
                    series: series.first { $0.memberIds.contains(item.id) },
                    isPaid: effectivePaidChargeIdsThisPeriod.contains(item.id),
                    isPending: pendingChargeIdsThisPeriod.contains(item.id),
                    onTogglePaid: { toggleManualPaid(for: item) }
                )
            } else {
                ChargeDetailView(item: item, accentTheme: accentTheme)
            }
        }
        .sheet(item: $transactionToShow) { transaction in
            AddTransactionView(transaction: transaction)
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(item: $plannedRefundEditor) { target in
            PlannedRefundEditorView(existing: target.refund) {
                recomputeChargeCaches()
                AppEventBus.shared.emitTransactionsChanged()
            }
            .presentationDetents([.medium, .large])
        }
        .onChange(of: appEventBus.transactionsChangedToken) {
            chosenDay = nil
            // Transaction modifiée depuis un autre onglet (catégorie réassignée, ajout, suppression…)
            // → Recharger le snapshot local pour que les charges reflètent l'état réel.
            loadAllTransactionsSnapshot()
            loadManualPaidIds()
        }
        .onChange(of: appEventBus.didDeleteAllDataToken) {
            chargeItemsCache = []
            paidChargeIdsCache = []
            pendingChargeIdsCache = []
            refundItemsCache = []
            receivedRefundIdsCache = []
            pendingRefundIdsCache = []
            endedChargeItemsCache = []
            endedRefundItemsCache = []
            allTransactions = []
        }
    }

    /// Skeleton affiché au chargement pour éviter le glitch visuel de la List.
    private var chargesSkeletonView: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Carte total (skeleton)
                VStack(spacing: 10) {
                    Text("Charges récurrentes")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                    RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                        .fill(AppDesign.captionColor.opacity(0.2))
                        .frame(width: 140, height: 40)
                    Text("équivalent mensuel")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .padding(.horizontal, AppDesign.horizontalPadding)
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                .padding(.horizontal, AppDesign.horizontalPadding)

                // En-tête section
                HStack(spacing: 10) {
                    Image(systemName: "repeat.circle.fill")
                        .font(.system(size: AppTypography.iconSizeMedium))
                        .foregroundStyle(AppDesign.orange)
                    Text("Détail des charges")
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.top, 8)

                // Lignes skeleton
                VStack(spacing: 0) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(AppDesign.captionColor.opacity(0.15))
                                .frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 6) {
                                Capsule()
                                    .fill(AppDesign.captionColor.opacity(0.2))
                                    .frame(width: 160, height: 14)
                                Capsule()
                                    .fill(AppDesign.captionColor.opacity(0.15))
                                    .frame(width: 100, height: 10)
                            }
                            Spacer()
                            Capsule()
                                .fill(AppDesign.captionColor.opacity(0.2))
                                .frame(width: 70, height: 14)
                        }
                        .padding(.vertical, 14)
                        .padding(.horizontal, AppDesign.horizontalPadding)
                        .background(AppDesign.cardBackground)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                .padding(.horizontal, AppDesign.horizontalPadding)
            }
            .padding(.vertical, 20)
        }
        .scrollIndicators(.hidden)
        .background(AppDesign.background)
    }

    /// Onglets de l'écran (le sélecteur n'est affiché que s'il existe au moins un remboursement récurrent).
    private enum ChargesTab: Hashable {
        case charges
        case refunds
    }

    private var hasRefunds: Bool { !refundItemsCache.isEmpty }

    /// Onglet réellement affiché : retombe sur Charges si le dernier remboursement disparaît.
    private var effectiveTab: ChargesTab { hasRefunds ? selectedTab : .charges }

    private var listContent: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if hasRefunds {
                    Picker("Affichage", selection: $selectedTab) {
                        Text("Charges (\(chargeItems.count))").tag(ChargesTab.charges)
                        Text("Remboursements (\(refundItemsCache.count))").tag(ChargesTab.refunds)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 16)
                    .padding(.horizontal, AppDesign.horizontalPadding)
                }

                switch effectiveTab {
                case .charges:
                    chargesTabContent
                case .refunds:
                    refundsTabContent
                }

                if !hasRefunds {
                    refundsHint
                        .padding(.horizontal, AppDesign.horizontalPadding)
                }

                Spacer(minLength: 24)
            }
        }
        .background(AppDesign.background.ignoresSafeArea())
        .refreshable {
            await AppMotion.waitForPullAnimation()
            loadAllTransactionsSnapshot()
            loadManualPaidIds()
            await loadPrices()
        }
    }

    private func loadPrices() async {
        let overview = await RecurringOverview.load(container: modelContext.container, profileId: profileManager.activeProfile.id)
        guard !Task.isCancelled else { return }
        prices = RecurringPrices(series: overview.series)
        series = overview.series
        arePricesLoaded = true
        recomputeChargeCaches()
    }

    /// En-tête d'un onglet : ce qu'il reste sur la période (grand chiffre), le total mensuel
    /// et la barre réglé / en cours / restant avec ses montants.
    private func remainingCard(
        title: String,
        remainingColor: Color,
        total: Double,
        done: Double,
        pending: Double,
        rest: Double,
        labels: (done: String, pending: String, rest: String),
        signPrefix: String = ""
    ) -> some View {
        let remaining = pending + rest
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                Text(remaining > 0.005 ? "\(signPrefix)\(remaining.currencyFormatted)" : "Tout est réglé")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .foregroundStyle(remaining > 0.005 ? remainingColor : AppDesign.emerald)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .blur(radius: maskAmounts && remaining > 0.005 ? 12 : 0)
                Text("sur \(signPrefix)\(total.currencyFormatted) / mois")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 8 : 0)
            }

            progressBar(
                total: total,
                done: done,
                pending: pending,
                rest: rest,
                labels: labels
            )
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }

    private func sectionHeader(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: AppTypography.iconSizeMedium))
                .foregroundStyle(color)
            Text(title)
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
        }
    }

    // MARK: - Onglet Charges

    private var chargesTabContent: some View {
        VStack(spacing: 16) {
            VStack(spacing: 12) {
                remainingCard(
                    title: "Reste à payer cette période",
                    remainingColor: AppDesign.titleColor,
                    total: totalChargesPerMonth,
                    done: alreadyPaidChargesPerMonth,
                    pending: pendingChargesAmount,
                    rest: remainingChargesPerMonth,
                    labels: ("Prélevé", "À venir", "Restant")
                )
            }
            .padding(.top, hasRefunds ? 0 : 16)
            .padding(.horizontal, AppDesign.horizontalPadding)

            HStack(spacing: 10) {
                shortcutButton(icon: "calendar.badge.clock", title: "Calendrier") {
                    ForecastCalendarView(profile: profileManager.activeProfile, accentTheme: accentTheme)
                }
                shortcutButton(icon: "eurosign.circle.fill", title: "Coût annuel") {
                    SubscriptionsOverviewView(accentTheme: accentTheme)
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)

            // Liste des charges
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: "repeat.circle.fill", color: AppDesign.orange, title: "Détail des charges")

                if chargeItems.isEmpty {
                    Text("Aucune charge récurrente enregistrée.")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 24)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(chargeItems, id: \.id) { item in
                            Button {
                                chargeDetailItem = item
                            } label: {
                                RecurringChargeRow(
                                    icon: item.category?.icon ?? "repeat.circle.fill",
                                    color: item.category?.resolvedSwatchColor(accentTheme: accentTheme) ?? accentTheme.accent,
                                    name: item.listDisplayMerchant,
                                    monthlyAmount: item.monthlyEquivalent,
                                    baseAmount: item.amount,
                                    frequency: item.frequency,
                                    isPaid: effectivePaidChargeIdsThisPeriod.contains(item.id),
                                    isPending: pendingChargeIdsThisPeriod.contains(item.id),
                                    endDate: item.endDate,
                                    onTogglePaid: { toggleManualPaid(for: item) },
                                    maskAmounts: maskAmounts
                                )
                                .padding(.horizontal, AppDesign.cardPadding)
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                if let tx = fetchTransaction(id: item.representativeTransactionId) {
                                    Button {
                                        transactionToShow = tx
                                    } label: {
                                        Label("Voir la transaction d’origine", systemImage: "doc.text")
                                    }
                                }
                            }

                            if item.id != chargeItems.last?.id {
                                Divider()
                                    .padding(.leading, AppDesign.cardPadding + 40) // 40 = diamètre icône
                            }
                        }
                    }
                    .background(AppDesign.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                }

                endedSection(endedChargeItemsCache)
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 8)
        }
    }

    private func shortcutButton<Destination: View>(icon: String, title: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(accentTheme.accent)
                Text(title)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.subheadline.weight(.medium))
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Remboursements récurrents

    /// Charges divisées par 2 (« J'en ai payé que la moitié ») : risque de double comptage avec un remboursement.
    private var hasHalvedCharges: Bool {
        chargeItems.contains { (transactionById[$0.representativeTransactionId]?.recurrenceDivisor ?? 1) > 1 }
    }

    /// Rappel discret de la fonction quand aucun remboursement récurrent n'existe (pas d'onglet dans ce cas).
    private var refundsHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                "Mutuelle, participation employeur… Un remboursement attendu est ajouté au solde après charges tant qu’il n’est pas reçu.",
                systemImage: IncomeSource.refund.icon
            )
            .font(.caption)
            .foregroundStyle(AppDesign.captionColor)
            addPlannedRefundButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private var addPlannedRefundButton: some View {
        Button {
            plannedRefundEditor = PlannedRefundEditorTarget(refund: nil)
        } label: {
            Label("Ajouter un remboursement attendu", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppDesign.emerald)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Onglet Remboursements

    private var refundsTabContent: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                remainingCard(
                    title: "Reste à recevoir cette période",
                    remainingColor: AppDesign.emerald,
                    total: totalRefundsPerMonth,
                    done: receivedRefundsAmount,
                    pending: pendingRefundsAmount,
                    rest: expectedRefundsAmount,
                    labels: ("Reçu", "En cours", "Attendu"),
                    signPrefix: "+"
                )

                if hasHalvedCharges {
                    Label("Une charge est aussi marquée « payée à moitié » : si ce remboursement couvre déjà cette part, elle est déduite deux fois. Gardez la charge entière et comptez le remboursement.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(AppDesign.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)

            // Liste des remboursements
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(icon: IncomeSource.refund.icon, color: AppDesign.emerald, title: "Détail des remboursements")

                LazyVStack(spacing: 0) {
                    ForEach(refundItemsCache, id: \.id) { item in
                        Button {
                            if item.isPlanned {
                                openPlannedRefundEditor(id: item.id)
                            } else {
                                chargeDetailItem = item
                            }
                        } label: {
                            RecurringChargeRow(
                                icon: item.isPlanned ? "calendar.badge.clock" : IncomeSource.refund.icon,
                                color: AppDesign.emerald,
                                name: item.listDisplayMerchant,
                                monthlyAmount: item.monthlyEquivalent,
                                baseAmount: item.amount,
                                frequency: item.frequency,
                                isPaid: effectivePaidChargeIdsThisPeriod.contains(item.id),
                                isPending: pendingChargeIdsThisPeriod.contains(item.id),
                                isRefund: true,
                                isVariableAmount: item.isVariableAmount,
                                isOneShot: item.isOneShot,
                                endDate: item.endDate,
                                onTogglePaid: { toggleManualPaid(for: item) },
                                maskAmounts: maskAmounts
                            )
                            .padding(.horizontal, AppDesign.cardPadding)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if item.isPlanned {
                                Button(role: .destructive) {
                                    PlannedRefundStore.remove(id: item.id)
                                    recomputeChargeCaches()
                                    AppEventBus.shared.emitTransactionsChanged()
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                            } else if let tx = fetchTransaction(id: item.representativeTransactionId) {
                                Button {
                                    transactionToShow = tx
                                } label: {
                                    Label("Voir la transaction d’origine", systemImage: "doc.text")
                                }
                            }
                        }

                        if item.id != refundItemsCache.last?.id {
                            Divider()
                                .padding(.leading, AppDesign.cardPadding + 40) // 40 = diamètre icône
                        }
                    }
                }
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))

                addPlannedRefundButton
                    .padding(.top, 4)

                endedSection(endedRefundItemsCache)
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 8)
        }
    }

    /// Séries terminées (dernière échéance passée) : hors totaux, ouvrables pour prolonger ou retirer la fin.
    @ViewBuilder
    private func endedSection(_ items: [ChargeItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Terminées")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(.top, 8)
                VStack(spacing: 0) {
                    ForEach(items, id: \.id) { item in
                        Button {
                            if item.isPlanned {
                                openPlannedRefundEditor(id: item.id)
                            } else {
                                chargeDetailItem = item
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.listDisplayMerchant)
                                        .font(.subheadline)
                                        .foregroundStyle(AppDesign.titleColor)
                                        .lineLimit(1)
                                    if let endDate = item.endDate {
                                        Text("Terminée en \(endDate.monthYearString.lowercased())")
                                            .font(.caption)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                }
                                Spacer()
                                Text(item.isRefund ? "+\(item.monthlyEquivalent.currencyFormatted)" : item.monthlyEquivalent.currencyFormatted)
                                    .font(.subheadline)
                                    .foregroundStyle(AppDesign.captionColor)
                                    .blur(radius: maskAmounts ? 12 : 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                            .padding(.horizontal, AppDesign.cardPadding)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if item.id != items.last?.id {
                            Divider().padding(.leading, AppDesign.cardPadding)
                        }
                    }
                }
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                .opacity(0.8)
            }
        }
    }

    private func openPlannedRefundEditor(id: UUID) {
        guard let refund = PlannedRefundStore.all().first(where: { $0.id == id }) else { return }
        plannedRefundEditor = PlannedRefundEditorTarget(refund: refund)
    }

    @State private var transactionById: [UUID: Transaction] = [:]

    private func fetchTransaction(id: UUID) -> Transaction? {
        transactionById[id]
    }

    private func buildTransactionLookup() {
        var dict: [UUID: Transaction] = [:]
        for tx in allTransactions {
            dict[tx.id] = tx
        }
        transactionById = dict
    }
}

// MARK: - Affichage en courbe

extension ChargesView {
    /// Ce qu'il reste à payer, jour après jour : la courbe descend à chaque charge qui passe.
    private struct CurveDays {
        let start: Date
        let today: Int
        let end: Int
        let days: [UUID: Int]
        let remaining: [Double]

        func date(_ day: Int) -> Date { Calendar.current.date(byAdding: .day, value: day, to: start) ?? start }
    }

    private func dueDate(_ item: ChargeItem) -> Date? {
        guard let match = series.first(where: { $0.memberIds.contains(item.id) }) else { return nil }
        return effectivePaidChargeIdsThisPeriod.contains(item.id) ? match.lastDate : match.nextDate
    }

    private var curveDays: CurveDays {
        let cal = Calendar.current
        let nowDay = cal.startOfDay(for: Date())
        let start = min(cal.startOfDay(for: currentPeriod.start), nowDay)
        let today = RecurrenceCalendar.days(from: start, to: nowDay)
        let end = max(today + 1, nextSalary.map { RecurrenceCalendar.days(from: start, to: $0) } ?? today + 1)
        var days: [UUID: Int] = [:]
        var remaining = [Double](repeating: totalChargesPerMonth, count: end + 1)
        for item in chargeItems {
            let isPaid = effectivePaidChargeIdsThisPeriod.contains(item.id)
            let wanted = dueDate(item).map { RecurrenceCalendar.days(from: start, to: $0) }
            // Passée : au plus tard aujourd'hui. À venir : au plus tôt demain.
            let day = isPaid ? min(today, max(0, wanted ?? 0)) : min(end, max(today + 1, wanted ?? end))
            days[item.id] = day
            for index in day...end { remaining[index] -= item.monthlyEquivalent }
        }
        return CurveDays(start: start, today: today, end: end, days: days, remaining: remaining.map { max(0, $0) })
    }

    private var curveContent: some View {
        let days = curveDays
        let upcoming = chargeItems.filter { !effectivePaidChargeIdsThisPeriod.contains($0.id) }
            .sorted { (days.days[$0.id] ?? 0, $1.monthlyEquivalent) < (days.days[$1.id] ?? 0, $0.monthlyEquivalent) }
        return CurveScreen(
            tab: CurveTab.charges,
            tone: .charges,
            reading: curveReading(days),
            trace: CurveTrace(
                values: days.remaining,
                isSoftened: true,
                selected: chosenDay ?? days.today,
                today: days.today,
                marks: Set(upcoming.compactMap { days.days[$0.id] }).sorted(),
                axis: curveAxis(days)
            ),
            isMasked: maskAmounts,
            isBusy: !arePricesLoaded,
            onSelect: { chosenDay = $0 == days.today ? nil : $0 },
            onReset: chosenDay == nil ? nil : { chosenDay = nil }
        ) {
            if arePricesLoaded {
                VStack(spacing: CurvePalette.cardSpacing) { curveList(days: days) }
                    .animation(AppMotion.easeShort, value: chosenDay)
            }
        }
        #if DEBUG
        // Captures d'écran automatiques : choisir un jour sur la courbe.
        .task {
            let wanted = UserDefaults.standard.integer(forKey: "courbeJour")
            guard wanted > 0 else { return }
            try? await Task.sleep(for: .seconds(4))
            chosenDay = wanted
        }
        #endif
        .openForScreenshots { chargeDetailItem = chargeItems.first }
        // L'écran reste en mémoire : relire les opérations après une synchro et au retour dans l'app.
        .onChange(of: DashboardViewModel.retainedViewModel(forProfileId: profileManager.activeProfile.id).lastSyncDate) {
            reloadCurve()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadCurve() }
        }
    }

    private func curveAxis(_ days: CurveDays) -> [CurveAxisLabel] {
        var labels = [CurveAxisLabel(index: 0, text: CurveDates.dayShort(days.date(0)))]
        let place = Double(days.today) / Double(days.end)
        if place > 0.3, place < 0.7 { labels.append(CurveAxisLabel(index: days.today, text: "Aujourd’hui")) }
        labels.append(CurveAxisLabel(index: days.end, text: CurveDates.dayShort(days.date(days.end))))
        return labels
    }

    private func reloadCurve() {
        chosenDay = nil
        loadAllTransactionsSnapshot()
        loadManualPaidIds()
        Task { await loadPrices() }
    }

    private func curveReading(_ days: CurveDays) -> CurveReading {
        if let chosenDay, days.remaining.indices.contains(chosenDay) {
            let date = CurveDates.long(days.date(chosenDay)).capitalizedFirst
            let due = chargeItems.filter { days.days[$0.id] == chosenDay }.reduce(0) { $0 + $1.monthlyEquivalent }
            return CurveReading(
                label: chosenDay < days.today ? "\(date), il restait à passer" : "\(date), il restera à passer",
                value: days.remaining[chosenDay].wholeEuros,
                figures: [CurveFigure(label: "Ce jour-là", value: due.wholeEuros)]
            )
        }
        return CurveReading(
            label: "Charges encore à passer",
            value: (pendingChargesAmount + remainingChargesPerMonth).currencyFormatted,
            caption: "sur \(totalChargesPerMonth.wholeEuros) ce mois-ci"
        )
    }

    // Pas de pile paresseuse : une charge qui change de prix y laissait son ancienne ligne à l'écran.
    @ViewBuilder
    private func curveList(days: CurveDays) -> some View {
        // Les charges suivent le jour choisi sur la courbe, comme le montant du haut.
        // Sans jour choisi, ce sont exactement celles passées et pas encore passées.
        let shownDay = chosenDay ?? days.today
        let upcoming = chargeItems.filter { (days.days[$0.id] ?? 0) > shownDay }
            .sorted { (days.days[$0.id] ?? 0, $1.monthlyEquivalent) < (days.days[$1.id] ?? 0, $0.monthlyEquivalent) }
        let paid = chargeItems.filter { (days.days[$0.id] ?? 0) <= shownDay }
            .sorted { (days.days[$0.id] ?? 0) > (days.days[$1.id] ?? 0) }
        let paidAmount: Double = paid.reduce(0) { $0 + $1.monthlyEquivalent }
        let ended = endedChargeItemsCache + endedRefundItemsCache
        let awaited: Double = pendingRefundsAmount + expectedRefundsAmount
        if chargeItems.isEmpty {
            CurveCard {
                Text("Aucune charge récurrente. « Détecter » les cherche dans tes opérations.")
                    .font(.subheadline)
                    .foregroundStyle(CurvePalette.dim)
                    .padding(.vertical, 6)
            }
        }
        if !upcoming.isEmpty || chosenDay != nil {
            CurveCard {
                CurveCardTitle(text: "À passer", trailing: "\(upcoming.count)")
                if upcoming.isEmpty {
                    Text("Plus aucune charge après ce jour")
                        .font(.subheadline)
                        .foregroundStyle(CurvePalette.dim)
                        .padding(.vertical, 8)
                }
                ForEach(upcoming) { item in
                    curveRow(
                        item, detail: increaseText(item) ?? upcomingDetail(item, days: days),
                        needsAttention: isLate(item, days: days) || increaseText(item) != nil,
                        date: dueDate(item)
                    )
                }
            }
        }
        curveShortcuts
        CurveCard {
            CurveCardTitle(
                text: "Remboursements",
                trailing: awaited > 0.5 ? "+" + awaited.wholeEuros : nil,
                trailingColor: CurvePalette.plus, isMasked: maskAmounts
            )
            if hasHalvedCharges, hasRefunds {
                Text("Une charge est aussi marquée « payée à moitié » : garde-la entière si un remboursement couvre déjà cette part.")
                    .font(.footnote)
                    .foregroundStyle(AppDesign.orange)
                    .padding(.vertical, 4)
            }
            ForEach(refundItemsCache) { item in
                curveRow(item, detail: effectivePaidChargeIdsThisPeriod.contains(item.id) ? "Reçu"
                    : pendingChargeIdsThisPeriod.contains(item.id) ? "En cours" : "Attendu")
            }
            Button {
                plannedRefundEditor = PlannedRefundEditorTarget(refund: nil)
            } label: {
                Text("Ajouter un remboursement attendu")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CurvePalette.plus)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, -8)
        }
        if !paid.isEmpty {
            CurveFold(title: "Déjà passées", trailing: paidAmount.wholeEuros, isMasked: maskAmounts) {
                ForEach(paid) { item in
                    curveRow(item, detail: increaseText(item) ?? dueDate(item).map { CurveDates.short($0) } ?? "Ce mois-ci",
                             needsAttention: increaseText(item) != nil)
                }
            }
        }
        if !ended.isEmpty {
            CurveFold(title: "Terminées", trailing: "\(ended.count)") {
                ForEach(ended) { item in
                    curveRow(item, detail: item.endDate.map { "Terminée en \($0.monthYearString.lowercased())" } ?? "Terminée", isEnded: true)
                }
            }
        }
    }

    /// Hausse récente, à la place de la date déjà visible sur la ligne.
    private func increaseText(_ item: ChargeItem) -> String? {
        guard !maskAmounts, let increase = recentIncreases.first(where: { $0.memberIds.contains(item.id) })?.increase else { return nil }
        return "+\(increase.currencyFormatted) depuis peu"
    }

    private func isLate(_ item: ChargeItem, days: CurveDays) -> Bool {
        guard !pendingChargeIdsThisPeriod.contains(item.id), !effectivePaidChargeIdsThisPeriod.contains(item.id), let date = dueDate(item) else { return false }
        return RecurrenceCalendar.days(from: days.start, to: date) < days.today
    }

    private func upcomingDetail(_ item: ChargeItem, days: CurveDays) -> String {
        if pendingChargeIdsThisPeriod.contains(item.id) { return "En attente à la banque" }
        guard let date = dueDate(item) else { return item.frequency.label }
        // Déjà passée, mais pas encore au jour choisi sur la courbe.
        if effectivePaidChargeIdsThisPeriod.contains(item.id) { return "Passée le \(CurveDates.short(date))" }
        let day = RecurrenceCalendar.days(from: days.start, to: date)
        if day < days.today { return "En retard, prévue le \(CurveDates.short(date))" }
        let text = day == days.today ? "Aujourd’hui" : CurveDates.short(date).capitalizedFirst
        return item.frequency == .monthly || maskAmounts
            ? text
            : "\(text) · \(item.amount.currencyFormatted) \(item.frequency.label.lowercased())"
    }

    /// Hausses arrivées depuis un mois environ (au-delà, ce n'est plus une nouvelle).
    private var recentIncreases: [RecurringSeries] {
        let limit = Calendar.current.date(byAdding: .day, value: -35, to: Date()) ?? Date()
        return series.filter { !$0.isIncome && !$0.isStopped && $0.increase != nil && ($0.changeDate ?? .distantPast) >= limit }
    }

    private var curveShortcuts: some View {
        HStack(alignment: .top, spacing: 8) {
            curveShortcut("Calendrier", icon: "calendar") {
                ForecastCalendarView(profile: profileManager.activeProfile, accentTheme: accentTheme)
            }
            curveShortcut("Coût annuel", icon: "eurosign.circle") { SubscriptionsOverviewView(accentTheme: accentTheme) }
            curveShortcut("Détecter", icon: "wand.and.stars") { RecurrenceDetectorView() }
            curveShortcut("Partage", icon: "person.2") { SharedAccountView(profile: profileManager.activeProfile) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func curveShortcut<Destination: View>(
        _ title: String, icon: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination().toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(CurvePalette.ink)
                    .frame(width: 48, height: 48)
                    .background(CurvePalette.card, in: RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(CurvePalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Toucher la ligne ouvre le détail, où l'on peut aussi la marquer comme passée ; un appui long le fait directement.
    private func curveRow(
        _ item: ChargeItem, detail: String, needsAttention: Bool = false, date: Date? = nil, isEnded: Bool = false
    ) -> some View {
        let isPaid = effectivePaidChargeIdsThisPeriod.contains(item.id)
        return Button {
            if item.isPlanned {
                openPlannedRefundEditor(id: item.id)
            } else {
                chargeDetailItem = item
            }
        } label: {
            CurveRow(
                title: BankLabel.pretty(item.listDisplayMerchant),
                detail: detail,
                value: (item.isRefund ? "+" : "") + item.monthlyEquivalent.currencyFormatted,
                valueColor: item.isRefund ? CurvePalette.plus : CurvePalette.ink,
                detailColor: needsAttention ? AppDesign.orange : CurvePalette.dim,
                isMasked: maskAmounts,
                isFaded: isPaid || isEnded,
                icon: chargeIcon(item),
                iconColor: item.isRefund ? CurvePalette.plus : item.category?.resolvedSwatchColor(accentTheme: accentTheme) ?? CurvePalette.dim,
                hasInitial: true,
                date: date
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !isEnded {
                Button {
                    HapticService.mediumTap()
                    chosenDay = nil
                    toggleManualPaid(for: item)
                } label: {
                    Label(paidLabel(item, isPaid: isPaid), systemImage: isPaid ? "arrow.uturn.backward" : "checkmark")
                }
            }
            if item.isPlanned {
                Button(role: .destructive) {
                    PlannedRefundStore.remove(id: item.id)
                    recomputeChargeCaches()
                    AppEventBus.shared.emitTransactionsChanged()
                } label: {
                    Label("Supprimer", systemImage: "trash")
                }
            } else if let tx = fetchTransaction(id: item.representativeTransactionId) {
                Button { transactionToShow = tx } label: {
                    Label("Voir la transaction d’origine", systemImage: "doc.text")
                }
            }
        }
    }

    private func paidLabel(_ item: ChargeItem, isPaid: Bool) -> String {
        if item.isRefund { return isPaid ? "Marquer comme pas encore reçu" : "Marquer comme reçu" }
        return isPaid ? "Marquer comme pas encore passée" : "Marquer comme passée"
    }

    /// « Abonnements » a la même icône de répétition que toutes les charges : l'initiale dit mieux de quoi il s'agit.
    private func chargeIcon(_ item: ChargeItem) -> String? {
        if item.isRefund { return item.category?.icon ?? IncomeSource.refund.icon }
        return item.category.flatMap { $0.icon.hasPrefix("repeat") ? nil : $0.icon }
    }
}

// MARK: - Ligne d'une charge
private struct RecurringChargeRow: View, Equatable {
    let icon: String
    let color: Color
    let name: String
    let monthlyAmount: Double
    let baseAmount: Double
    let frequency: RecurrenceFrequency
    let isPaid: Bool
    var isPending: Bool = false
    /// Remboursement (montant en vert, préfixe « + », coche = « reçu »).
    var isRefund: Bool = false
    /// Montant estimé (remboursement à montant variable).
    var isVariableAmount: Bool = false
    var isOneShot: Bool = false
    var endDate: Date?
    let onTogglePaid: () -> Void
    var maskAmounts: Bool = false

    static func == (lhs: RecurringChargeRow, rhs: RecurringChargeRow) -> Bool {
        lhs.icon == rhs.icon && lhs.name == rhs.name && lhs.monthlyAmount == rhs.monthlyAmount
        && lhs.baseAmount == rhs.baseAmount && lhs.frequency == rhs.frequency
        && lhs.isPaid == rhs.isPaid && lhs.isPending == rhs.isPending && lhs.isRefund == rhs.isRefund
        && lhs.isVariableAmount == rhs.isVariableAmount && lhs.maskAmounts == rhs.maskAmounts
        && lhs.isOneShot == rhs.isOneShot && lhs.endDate == rhs.endDate
    }

    private var subtitle: String {
        let amount = isVariableAmount ? "≈ \(baseAmount.currencyFormatted)" : baseAmount.currencyFormatted
        if isOneShot { return "\(amount) • Une fois" }
        var parts = [amount, frequency.label]
        if isVariableAmount { parts.append("variable") }
        if let endDate { parts.append("jusqu’en \(endDate.monthYearString.lowercased())") }
        return parts.joined(separator: " • ")
    }

    private var unpaidAmountColor: Color { isRefund ? AppDesign.emerald : AppDesign.titleColor }

    private var toggleAccessibilityLabel: String {
        if isRefund {
            return isPaid ? "Marquer comme non reçu ce mois-ci" : "Marquer comme reçu ce mois-ci"
        }
        return isPaid ? "Marquer comme non payée ce mois-ci" : "Marquer comme payée ce mois-ci"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: AppTypography.iconSizeMedium))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 12 : 0)
                if isPending && !isPaid {
                    Text("À venir")
                        .font(.caption2)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AppDesign.orange.opacity(0.12))
                        .clipShape(Capsule())
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(isRefund ? "+\(monthlyAmount.currencyFormatted)" : monthlyAmount.currencyFormatted)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(isPaid ? AppDesign.captionColor : unpaidAmountColor)
                    .blur(radius: maskAmounts ? 12 : 0)

                Button {
                    HapticService.mediumTap()
                    onTogglePaid()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.clear)
                            .frame(width: 40, height: 40)
                        Image(systemName: isPaid ? "checkmark.circle.fill" : (isPending ? "clock.circle.fill" : "circle"))
                            .font(.title3)
                            .foregroundStyle(isPaid ? AppDesign.emerald : (isPending ? AppDesign.orange : AppDesign.captionColor))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(toggleAccessibilityLabel)
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Détail d'une charge (option « divisé par 2 »)
private struct ChargeDetailView: View {
    let item: ChargeItem
    var accentTheme: AccentTheme = ThemeStore.current
    var series: RecurringSeries?
    var isPaid = false
    var isPending = false
    /// Fourni par l'affichage en courbe : la page prend alors sa présentation.
    var onTogglePaid: (() -> Void)?
    /// Derniers prélèvements, du plus récent au plus ancien.
    @State private var payments: [(id: UUID, date: Date, amount: Double)] = []
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @State private var isDividedByTwo: Bool = false
    @State private var isVariableAmount: Bool = false
    @State private var hasEndDate: Bool = false
    @State private var endDate: Date = Date()
    @State private var representativeTransaction: Transaction?
    @State private var showRemoveConfirmation = false

    private var monthlyDisplay: Double {
        // Remboursements : `item` porte l'estimation (montant variable) calculée par la liste.
        if item.isRefund { return item.monthlyEquivalent }
        // `item.amount` suit le prix en cours ; la transaction d'origine peut porter l'ancien.
        return Transaction.monthlyEquivalent(of: item.amount, frequency: item.frequency, divisor: representativeTransaction?.recurrenceDivisor)
    }

    var body: some View {
        Group {
            if let onTogglePaid { curveContent(onTogglePaid) } else { classicContent }
        }
        .onAppear {
            loadPayments()
            if representativeTransaction == nil, let tx = loadTransaction() {
                representativeTransaction = tx
                isDividedByTwo = (tx.recurrenceDivisor ?? 1) == 2
                isVariableAmount = VariableRefundStore.isVariable(tx)
                if let end = RecurrenceEndStore.endDate(for: tx) {
                    hasEndDate = true
                    endDate = end
                } else {
                    endDate = Calendar.current.date(byAdding: .month, value: 2, to: Date()) ?? Date()
                }
            }
        }
        .onChange(of: appEventBus.didDeleteAllDataToken) {
            representativeTransaction = nil
        }
        .alert(item.isRefund ? "Retirer des remboursements récurrents ?" : "Retirer des charges récurrentes ?", isPresented: $showRemoveConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Retirer", role: .destructive) {
                guard let tx = representativeTransaction else { return }
                removeCharge(tx)
            }
        }
    }

    private var classicContent: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                chargeSummaryCard
                if item.isRefund {
                    variableAmountCard
                } else {
                    repartitionCard
                }
                endDateCard
                removeCard
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 100)
        }
        .background(AppDesign.background)
        .navigationTitle(item.listDisplayMerchant)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Présentation en courbe

    private func curveContent(_ onTogglePaid: @escaping () -> Void) -> some View {
        CurvePage(
            title: BankLabel.pretty(item.listDisplayMerchant),
            tone: .charges,
            reading: curveReading,
            values: payments.isEmpty ? [item.amount, item.amount] : payments.reversed().map(\.amount),
            isMasked: maskAmounts
        ) {
            CurveCard {
                Toggle(isOn: Binding(get: { isPaid }, set: { _ in
                    HapticService.mediumTap()
                    onTogglePaid()
                })) {
                    CurveRow(title: statusTitle, detail: statusDetail)
                }
                if let tx = representativeTransaction { mainOption(tx) }
            }
            .tint(CurvePalette.plus)

            if let series, let previous = series.previousAmount, let increase = series.increase, let date = series.changeDate {
                CurveNote(
                    title: "Prix en hausse depuis le \(CurveDates.short(date))",
                    detail: "\(previous.currencyFormatted) avant, \(series.amount.currencyFormatted) maintenant (+\(increase.currencyFormatted))",
                    isMasked: maskAmounts
                )
            }

            if !payments.isEmpty {
                CurveCard {
                    CurveCardTitle(text: item.isRefund ? "Derniers virements" : "Derniers prélèvements")
                    ForEach(payments, id: \.id) { payment in
                        CurveRow(
                            title: CurveDates.monthYear(payment.date).capitalizedFirst,
                            value: payment.amount.currencyFormatted,
                            isMasked: maskAmounts,
                            date: payment.date
                        )
                    }
                }
            }

            if representativeTransaction != nil {
                CurveFold(title: "Plus d’options") {
                    endOption
                    Button {
                        HapticService.mediumTap()
                        showRemoveConfirmation = true
                    } label: {
                        Label(item.isRefund ? "Retirer des remboursements" : "Retirer des charges", systemImage: "trash")
                            .font(.body.weight(.medium))
                            .foregroundStyle(CurvePalette.problem)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var curveReading: CurveReading {
        var figures: [CurveFigure] = []
        if item.frequency != .monthly || monthlyDisplay != item.amount {
            figures.append(CurveFigure(label: item.frequency.label, value: item.amount.wholeEuros))
        }
        figures.append(CurveFigure(label: "Par an", value: (monthlyDisplay * 12).wholeEuros))
        if let series, !series.isStopped {
            figures.append(CurveFigure(label: "Prochaine", value: series.nextDate.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))))
        }
        return CurveReading(label: item.isVariableAmount ? "Par mois, en moyenne" : "Par mois", value: monthlyDisplay.currencyFormatted, figures: figures)
    }

    private var statusTitle: String {
        if item.isRefund { return isPaid ? "Reçu ce mois-ci" : isPending ? "En attente à la banque" : "Pas encore reçu" }
        return isPaid ? "Passée ce mois-ci" : isPending ? "En attente à la banque" : "Pas encore passée"
    }

    private var statusDetail: String? {
        guard let series else { return nil }
        if isPaid { return "Le \(CurveDates.short(series.lastDate))" }
        let isLate = series.nextDate < Calendar.current.startOfDay(for: Date())
        return (isLate ? "En retard, attendue le " : "Prévue le ") + CurveDates.short(series.nextDate)
    }

    @ViewBuilder
    private func mainOption(_ tx: Transaction) -> some View {
        Group {
            if item.isRefund {
                Toggle("Montant variable", isOn: $isVariableAmount)
                    .onChange(of: isVariableAmount) { _, newValue in
                        guard newValue != VariableRefundStore.isVariable(tx) else { return }
                        VariableRefundStore.setVariable(newValue, for: tx)
                        AppEventBus.shared.emitManualChargesChanged()
                    }
            } else {
                Toggle("Je n’en paie que la moitié", isOn: $isDividedByTwo)
                    .onChange(of: isDividedByTwo) { _, newValue in
                        let divisor = newValue ? 2 : 1
                        guard divisor != (tx.recurrenceDivisor ?? 1) else { return }
                        applyDivisor(divisor, to: tx)
                    }
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(CurvePalette.ink)
        .frame(minHeight: 48)
    }

    private var endOption: some View {
        VStack(spacing: 8) {
            Toggle("S’arrête à une date", isOn: $hasEndDate)
            if hasEndDate {
                DatePicker("Dernière échéance", selection: $endDate, displayedComponents: .date)
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(CurvePalette.ink)
        .tint(CurvePalette.plus)
        .frame(minHeight: 48)
        .onChange(of: hasEndDate) { _, _ in saveEndDate() }
        .onChange(of: endDate) { _, _ in if hasEndDate { saveEndDate() } }
    }

    private func loadPayments() {
        guard let series else { return }
        let ids = Array(series.memberIds.union(series.newPriceIds).union(series.obsoleteIds))
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { ids.contains($0.id) },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 12
        do {
            payments = try modelContext.fetch(descriptor).map { ($0.id, $0.date, $0.amount) }
        } catch {
            AppLogger.data.error("Détail d'une charge : historique illisible — \(error.localizedDescription)")
        }
    }

    // MARK: - Carte résumé de la charge
    private var chargeSummaryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                        .fill((item.category?.resolvedSwatchColor(accentTheme: accentTheme) ?? accentTheme.accent).opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: item.category?.icon ?? "creditcard.fill")
                        .font(.system(size: AppTypography.iconSizeMedium))
                        .foregroundStyle(item.category?.resolvedSwatchColor(accentTheme: accentTheme) ?? accentTheme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.listDisplayMerchant)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("\(item.amount.currencyFormatted) · \(item.frequency.label)")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                        .blur(radius: maskAmounts ? 12 : 0)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(item.isVariableAmount ? "Équivalent mensuel (estimé)" : "Équivalent mensuel")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                Text(monthlyDisplay.currencyFormatted)
                    .font(AppTypography.fontAmountMedium)
                    .foregroundStyle(item.isRefund ? AppDesign.emerald : AppDesign.titleColor)
                    .blur(radius: maskAmounts ? 12 : 0)
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
    }

    // MARK: - Carte répartition (divisé par 2)
    private var repartitionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "square.split.2x1.fill")
                    .foregroundStyle(AppDesign.orange)
                Text("Répartition")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
            }

            if let tx = representativeTransaction {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $isDividedByTwo) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("J'en ai payé que la moitié")
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.titleColor)
                            Text("Charge partagée (divisée par 2)")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    .tint(accentTheme.accent)
                    .onChange(of: isDividedByTwo) { _, newValue in
                        applyDivisor(newValue ? 2 : 1, to: tx)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(0.9)
                    Text("Chargement…")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
    }

    // MARK: - Carte montant variable (remboursements)
    private var variableAmountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "waveform.path.ecg")
                    .foregroundStyle(AppDesign.emerald)
                Text("Montant")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
            }

            if let tx = representativeTransaction {
                Toggle(isOn: $isVariableAmount) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Montant variable")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Reconnu par l’émetteur, quel que soit le montant (au moins la moitié du montant habituel). Montant attendu = moyenne des 3 derniers virements.")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
                .tint(accentTheme.accent)
                .onChange(of: isVariableAmount) { _, newValue in
                    guard newValue != VariableRefundStore.isVariable(tx) else { return }
                    VariableRefundStore.setVariable(newValue, for: tx)
                    AppEventBus.shared.emitManualChargesChanged()
                }
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(0.9)
                    Text("Chargement…")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
    }

    // MARK: - Carte date de fin
    private var endDateCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "calendar.badge.clock")
                    .foregroundStyle(item.isRefund ? AppDesign.emerald : AppDesign.orange)
                Text("Durée")
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
            }

            if representativeTransaction != nil {
                Toggle(isOn: $hasEndDate) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.isRefund ? "Remboursement limité dans le temps" : "Charge limitée dans le temps")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Après la dernière échéance, elle ne compte plus dans les totaux ni le solde après charges.")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
                .tint(accentTheme.accent)
                if hasEndDate {
                    DatePicker("Dernière échéance", selection: $endDate, displayedComponents: .date)
                        .font(.subheadline)
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
        .onChange(of: hasEndDate) { _, _ in saveEndDate() }
        .onChange(of: endDate) { _, _ in if hasEndDate { saveEndDate() } }
    }

    private func saveEndDate() {
        guard let tx = representativeTransaction else { return }
        let newValue: Date? = hasEndDate ? endDate : nil
        let current = RecurrenceEndStore.endDate(for: tx)
        let normalized = newValue.map { Calendar.current.startOfDay(for: $0) }
        guard normalized != current else { return }
        RecurrenceEndStore.setEndDate(newValue, for: tx)
        AppEventBus.shared.emitManualChargesChanged()
    }

    // MARK: - Carte retirer des charges
    private var removeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let _ = representativeTransaction {
                Button {
                    HapticService.mediumTap()
                    showRemoveConfirmation = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "trash")
                            .font(.system(size: 16))
                        Text(item.isRefund ? "Retirer des remboursements récurrents" : "Retirer des charges récurrentes")
                            .font(.subheadline)
                            .fontWeight(.medium)
                    }
                    .foregroundStyle(AppDesign.rose)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(0.9)
                    Text("Chargement…")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
        .padding(.horizontal, AppDesign.cardPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
    }

    private func loadTransaction() -> Transaction? {
        let id = item.representativeTransactionId
        var descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in t.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func applyDivisor(_ divisor: Int, to tx: Transaction) {
        tx.recurrenceDivisor = divisor == 1 ? nil : divisor
        modelContext.safeSave()
        AppEventBus.shared.emitTransactionsChanged()
    }

    /// Marque toutes les transactions correspondantes comme non-récurrentes.
    private func removeCharge(_ representative: Transaction) {
        let merchant = representative.merchant
        let amount = representative.amount
        let freqRaw = representative.recurrenceFrequencyRaw ?? ""
        let twoYearsAgo = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in t.date >= twoYearsAgo }
        )
        descriptor.fetchLimit = 3000
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let matching: [Transaction]
        if VariableRefundStore.isVariable(representative) {
            // Série à montant variable : tous les remboursements récurrents du même émetteur.
            let label = RecurringChargeMatching.recurringNormalizedLabel(for: representative)
            matching = all.filter {
                $0.isRecurringRefund && RecurringChargeMatching.recurringNormalizedLabel(for: $0) == label
            }
            VariableRefundStore.setVariable(false, for: representative)
        } else {
            matching = all.filter {
                $0.merchant == merchant && $0.amount == amount && ($0.recurrenceFrequencyRaw ?? "") == freqRaw
            }
        }
        for t in matching { t.isRecurrent = false; t.recurrenceFrequencyRaw = nil }
        modelContext.safeSave()
        AppEventBus.shared.emitTransactionsChanged()
        dismiss()
    }
}

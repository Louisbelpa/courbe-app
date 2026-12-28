import Foundation

/// Charge ou remboursement récurrent (une ligne par série : libellé + montant + fréquence).
struct ChargeItem: Identifiable, Hashable {
    let id: UUID
    let merchant: String
    let amount: Double
    let frequency: RecurrenceFrequency
    let category: Category?
    /// Montant par mois, arrondi au centime : les totaux sont la somme exacte des lignes affichées.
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

/// Charges et remboursements récurrents d'une période, et ce qui est déjà passé.
/// Seul endroit où ce calcul est fait : l'accueil (`DashboardRecurringEngine`) et `ChargesView` s'en servent tous les deux.
struct RecurringCharges {
    /// Au-delà, une opération en attente est un reste oublié par la banque : elle ne règle plus rien.
    static let pendingWindowDays = 45

    private(set) var charges: [ChargeItem] = []
    private(set) var refunds: [ChargeItem] = []
    /// Séries dont la dernière échéance est passée : hors totaux.
    private(set) var endedCharges: [ChargeItem] = []
    private(set) var endedRefunds: [ChargeItem] = []
    /// Libellés des charges de la période, pour les reconnaître dans les opérations à venir.
    private(set) var chargeKeys: Set<String> = []
    /// Charges débitées et remboursements reçus, trouvés dans les opérations (sans les coches manuelles).
    private(set) var bookedIds: Set<UUID> = []
    /// Reconnus dans une opération en attente à la banque.
    private(set) var awaitingBankIds: Set<UUID> = []

    init() {}

    /// - Parameters:
    ///   - transactions: les plus récentes d'abord (la première d'une série la représente).
    ///   - accountIds: comptes pris en compte (nil : tous, y compris masqués et épargne, comme l'écran Charges).
    ///   - prices: changements de prix déjà connus (nil : calculés ici).
    init(
        transactions: [Transaction],
        accountIds: Set<UUID>? = nil,
        periodStart: Date,
        periodEnd: Date,
        prices knownPrices: RecurringPrices? = nil,
        profileId: UUID? = nil,
        now: Date = Date()
    ) {
        let visible = transactions.filter { tx in
            guard !tx.isHidden else { return false }
            guard let accountIds, let account = tx.account else { return true }
            return accountIds.contains(account.id)
        }
        let isEnded: (Transaction) -> Bool = {
            RecurrenceEndStore.isEnded($0, periodStart: periodStart, profileId: profileId)
        }

        let pendingCutoff = Calendar.current.date(byAdding: .day, value: -Self.pendingWindowDays, to: now) ?? periodStart
        let booked = visible.filter { !$0.isPendingBankBooking && $0.date >= periodStart && $0.date < periodEnd }
        let awaiting = visible.filter { $0.isPendingBankBooking && $0.date >= pendingCutoff }

        // Charges
        let marked = visible.filter { $0.type == .expense && $0.isRecurrent }
        let active = marked.filter { !isEnded($0) }
        // Abonnement qui change de prix : attendre le nouveau montant, plus l'ancien.
        let prices = knownPrices ?? RecurringOverview.chargePrices(in: visible, recurring: active, profileId: profileId)
        let recurring = active.filter { !prices.obsoleteIds.contains($0.id) }
        charges = Self.items(for: recurring, prices: prices, profileId: profileId)
        endedCharges = Self.items(for: marked.filter(isEnded), prices: prices, profileId: profileId)
        let newPriceIds = prices.newPriceIds
        chargeKeys = Set((active + visible.filter { newPriceIds.contains($0.id) }).map { Transaction.recurringDisplayKey(for: $0) })

        let chargeIds = Set(charges.map(\.id))
        let representatives = recurring.filter { chargeIds.contains($0.id) }
        func paidCharges(by operations: [Transaction]) -> Set<UUID> {
            let expenses = operations.filter { $0.type == .expense }
            return RecurringChargeMatching.paidRepresentativeIds(
                recurringExpenses: recurring, paidCandidates: expenses, profileId: profileId
            ).union(prices.paidIds(among: representatives, candidates: expenses))
        }

        // Remboursements : même logique, côté revenus
        let incomeHistory = visible.filter { $0.type == .income }
        let markedRefunds = incomeHistory.filter(\.isRecurringRefund)
        let planned = PlannedRefundStore.transientRefunds(periodStart: periodStart, incomeHistory: incomeHistory, profileId: profileId)
        let recurringRefunds = markedRefunds.filter { !isEnded($0) } + planned
        let series = RecurringChargeMatching.refundSeries(
            recurringRefunds: recurringRefunds, incomeHistory: incomeHistory, profileId: profileId
        )
        let allPlanned = PlannedRefundStore.all(profileId: profileId)
        let plannedById = Dictionary(allPlanned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        refunds = series
            .compactMap { Self.item(for: $0, planned: plannedById[$0.representative.id], profileId: profileId) }
            .sorted(by: Self.isBefore)
        endedRefunds = Self.items(for: markedRefunds.filter(isEnded), prices: prices, profileId: profileId)
            + Self.endedItems(among: allPlanned, periodStart: periodStart)

        let references = RecurringChargeMatching.variableAmountReferences(for: series)
        func receivedRefunds(in operations: [Transaction]) -> Set<UUID> {
            RecurringChargeMatching.paidRepresentativeIds(
                recurringExpenses: recurringRefunds,
                paidCandidates: operations.filter { $0.type == .income },
                variableAmountReferences: references,
                profileId: profileId
            )
        }
        // Un virement peut aussi régler plusieurs remboursements d'un coup : cherché parmi ceux pas encore trouvés.
        func combinedRefunds(in operations: [Transaction], except found: Set<UUID>) -> Set<UUID> {
            RecurringChargeMatching.combinedReceivedRepresentativeIds(
                series: series, alreadyReceived: found, candidates: operations.filter { $0.type == .income }
            )
        }
        let received = receivedRefunds(in: booked)
        let arriving = receivedRefunds(in: awaiting)
        let combined = combinedRefunds(in: booked, except: received.union(arriving))
        let arrivingCombined = combinedRefunds(in: awaiting, except: received.union(arriving).union(combined))

        bookedIds = paidCharges(by: booked).union(received).union(combined)
        awaitingBankIds = paidCharges(by: awaiting).union(arriving).union(arrivingCombined).subtracting(bookedIds)
    }

    // MARK: - État d'une ligne

    /// Passées sur la période, coches manuelles comprises.
    func paidIds(marks: ManualChargeMarks) -> Set<UUID> {
        bookedIds.union(marks.paid).subtracting(marks.unpaid)
    }

    /// En attente à la banque, donc pas encore débitées ni reçues.
    func pendingIds(marks: ManualChargeMarks) -> Set<UUID> {
        awaitingBankIds.subtracting(marks.unpaid).subtracting(paidIds(marks: marks))
    }

    /// Ce qui n'est ni passé ni en attente à la banque : c'est ce que retire (ou ajoute) le solde après charges.
    func remaining(of items: [ChargeItem], marks: ManualChargeMarks) -> Double {
        let settled = paidIds(marks: marks).union(pendingIds(marks: marks))
        return Self.total(items.filter { !settled.contains($0.id) })
    }

    static func total(_ items: [ChargeItem]) -> Double {
        cents(items.reduce(0) { $0 + $1.monthlyEquivalent })
    }

    // MARK: - Lignes

    private static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    private static func isBefore(_ lhs: ChargeItem, _ rhs: ChargeItem) -> Bool {
        lhs.monthlyEquivalent > rhs.monthlyEquivalent
    }

    /// Une ligne par série (premier de la série = représentant).
    private static func items(for transactions: [Transaction], prices: RecurringPrices, profileId: UUID?) -> [ChargeItem] {
        Dictionary(grouping: transactions) { RecurringChargeMatching.recurringGroupingKey(for: $0, profileId: profileId) }
            .values
            .compactMap { group -> ChargeItem? in
                guard let first = group.first, let frequency = first.recurrenceFrequency else { return nil }
                let isRefund = first.type == .income
                let changed = isRefund ? nil : prices.changedSeries(for: first)
                return ChargeItem(
                    id: first.id,
                    merchant: first.merchant.isEmpty ? (isRefund ? first.displayTitle : "Sans libellé") : first.merchant,
                    amount: changed.map { $0.amount * Double(max(1, first.recurrenceDivisor ?? 1)) } ?? first.amount,
                    frequency: frequency,
                    category: isRefund ? nil : first.category,
                    monthlyEquivalent: cents(isRefund ? first.monthlyEquivalentAmount : prices.monthlyAmount(of: first)),
                    representativeTransactionId: first.id,
                    isRefund: isRefund,
                    endDate: RecurrenceEndStore.endDate(for: first, profileId: profileId)
                )
            }
            .sorted(by: isBefore)
    }

    private static func item(
        for series: RecurringChargeMatching.RefundSeries, planned: PlannedRefund?, profileId: UUID?
    ) -> ChargeItem? {
        let first = series.representative
        guard let frequency = first.recurrenceFrequency else { return nil }
        let endDate: Date?
        if let planned {
            endDate = planned.isOneShot ? nil : planned.endDate
        } else {
            endDate = RecurrenceEndStore.endDate(for: first, profileId: profileId)
        }
        return ChargeItem(
            id: first.id,
            merchant: first.merchant.isEmpty ? first.displayTitle : first.merchant,
            amount: series.expectedAmount,
            frequency: frequency,
            category: nil,
            monthlyEquivalent: cents(series.monthlyEquivalent),
            representativeTransactionId: first.id,
            isRefund: true,
            isVariableAmount: series.isVariableAmount,
            isPlanned: planned != nil,
            isOneShot: planned?.isOneShot ?? false,
            endDate: endDate
        )
    }

    /// Remboursements saisis à la main dont la dernière échéance est passée.
    private static func endedItems(among planned: [PlannedRefund], periodStart: Date) -> [ChargeItem] {
        let startDay = Calendar.current.startOfDay(for: periodStart)
        return planned.compactMap { refund -> ChargeItem? in
            guard !refund.isOneShot, let endDate = refund.endDate, endDate < startDay else { return nil }
            return ChargeItem(
                id: refund.id,
                merchant: refund.label,
                amount: refund.amount,
                frequency: refund.frequency,
                category: nil,
                monthlyEquivalent: cents(Transaction.monthlyEquivalent(of: refund.amount, frequency: refund.frequency, divisor: nil)),
                representativeTransactionId: refund.id,
                isRefund: true,
                isPlanned: true,
                endDate: endDate
            )
        }
    }
}

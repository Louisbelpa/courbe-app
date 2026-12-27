import Foundation

struct RecurringData {
    var chargesPerMonth: Double = 0
    var remaining: Double = 0
    var chargeKeys: Set<String> = []
    /// Équivalent mensuel des remboursements récurrents (mutuelle, participation employeur…).
    var refundsPerMonth: Double = 0
    /// Remboursements récurrents pas encore reçus sur la période (ajoutés au solde après charges).
    var refundsRemaining: Double = 0
}

enum DashboardRecurringEngine {
    static func compute(
        allTransactions: [Transaction],
        currentAccountIds: Set<UUID>,
        periodStart: Date,
        periodEnd: Date,
        profileId: UUID? = nil
    ) -> RecurringData {
        var result = RecurringData()

        let isOnCurrentAccount: (Transaction) -> Bool = { tx in
            tx.account == nil || currentAccountIds.contains(tx.account?.id ?? UUID())
        }

        let allRecurring = allTransactions.filter {
            $0.type == .expense && $0.isRecurrent && !$0.isHidden && isOnCurrentAccount($0)
                && !RecurrenceEndStore.isEnded($0, periodStart: periodStart, profileId: profileId)
        }
        // Abonnement qui change de prix : attendre le nouveau montant, plus l'ancien.
        let prices = RecurringOverview.chargePrices(
            in: allTransactions.filter(isOnCurrentAccount),
            recurring: allRecurring,
            profileId: profileId
        )
        let recurring = allRecurring.filter { !prices.obsoleteIds.contains($0.id) }
        let groupedByCharge = Dictionary(grouping: recurring) { RecurringChargeMatching.recurringGroupingKey(for: $0, profileId: profileId) }
        result.chargesPerMonth = monthlyTotal(of: groupedByCharge, prices: prices)
        let newPriceIds = prices.newPriceIds
        result.chargeKeys = Set((allRecurring + allTransactions.filter { newPriceIds.contains($0.id) })
            .map { Transaction.recurringDisplayKey(for: $0) })

        let keyDate = Int(periodStart.timeIntervalSince1970)
        let manualPaidKey = ProfileStore.defaultsKey("manualPaidCharges_\(keyDate)", optionalProfileId: profileId)
        let manualUnpaidKey = ProfileStore.defaultsKey("manualUnpaidCharges_\(keyDate)", optionalProfileId: profileId)
        let manualPaid = Set((UserDefaults.standard.array(forKey: manualPaidKey) as? [String])?.compactMap { UUID(uuidString: $0) } ?? [])
        let manualUnpaid = Set((UserDefaults.standard.array(forKey: manualUnpaidKey) as? [String])?.compactMap { UUID(uuidString: $0) } ?? [])

        // PDNG/OTHR : fenêtre glissante de 45 jours pour couvrir les périodes à cheval
        // sur deux mois calendaires, sans remonter à des PDNG anciennes qui provoqueraient
        // des faux positifs (charge marquée "payée" alors qu'elle ne l'est pas).
        let pendingCutoff = Calendar.current.date(byAdding: .day, value: -45, to: Date()) ?? periodStart
        let isInPeriodOrRecentPending: (Transaction) -> Bool = { tx in
            let isPending = tx.bankTransactionStatus == "PDNG" || tx.bankTransactionStatus == "OTHR"
            if isPending {
                return tx.date >= pendingCutoff
            }
            return tx.date >= periodStart && tx.date < periodEnd
        }

        let paidCandidates = allTransactions.filter { tx in
            tx.type == .expense && !tx.isHidden && isOnCurrentAccount(tx) && isInPeriodOrRecentPending(tx)
        }
        let autoPaidIds = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurring,
            paidCandidates: paidCandidates,
            profileId: profileId
        ).union(prices.paidIds(among: groupedByCharge.values.compactMap(\.first), candidates: paidCandidates))
        result.remaining = remainingTotal(
            of: groupedByCharge,
            prices: prices,
            autoPaidIds: autoPaidIds,
            manualPaid: manualPaid,
            manualUnpaid: manualUnpaid
        )

        // Remboursements récurrents : même logique que les charges, côté revenus.
        // Les coches manuelles partagent les mêmes clés UserDefaults (ids de transactions distincts).
        let realRecurringRefunds = allTransactions.filter {
            $0.isRecurringRefund && !$0.isHidden && isOnCurrentAccount($0)
                && !RecurrenceEndStore.isEnded($0, periodStart: periodStart, profileId: profileId)
        }
        let incomeHistory = allTransactions.filter { $0.type == .income && !$0.isHidden && isOnCurrentAccount($0) }
        let recurringRefunds = realRecurringRefunds + PlannedRefundStore.transientRefunds(
            periodStart: periodStart,
            incomeHistory: incomeHistory,
            profileId: profileId
        )
        let refundSeries = RecurringChargeMatching.refundSeries(
            recurringRefunds: recurringRefunds,
            incomeHistory: incomeHistory,
            profileId: profileId
        )
        let rawRefundsPerMonth = refundSeries.reduce(0) { $0 + (($1.monthlyEquivalent * 100).rounded() / 100) }
        result.refundsPerMonth = (rawRefundsPerMonth * 100).rounded() / 100

        let receivedCandidates = incomeHistory.filter(isInPeriodOrRecentPending)
        let individuallyReceivedIds = RecurringChargeMatching.paidRepresentativeIds(
            recurringExpenses: recurringRefunds,
            paidCandidates: receivedCandidates,
            variableAmountReferences: RecurringChargeMatching.variableAmountReferences(for: refundSeries),
            profileId: profileId
        )
        let autoReceivedIds = individuallyReceivedIds.union(RecurringChargeMatching.combinedReceivedRepresentativeIds(
            series: refundSeries,
            alreadyReceived: individuallyReceivedIds,
            candidates: receivedCandidates
        ))
        var refundsRemaining: Double = 0
        for series in refundSeries {
            let id = series.representative.id
            let effectiveReceived = (autoReceivedIds.contains(id) || manualPaid.contains(id)) && !manualUnpaid.contains(id)
            if !effectiveReceived { refundsRemaining += (series.monthlyEquivalent * 100).rounded() / 100 }
        }
        result.refundsRemaining = (refundsRemaining * 100).rounded() / 100
        return result
    }

    /// Somme des équivalents mensuels (un représentant par série).
    private static func monthlyTotal(of grouped: [String: [Transaction]], prices: RecurringPrices) -> Double {
        let raw = grouped.values.compactMap { txs -> Double? in
            txs.first.flatMap { t -> Double? in
                guard t.recurrenceFrequency != nil else { return nil }
                return ((prices.monthlyAmount(of: t) * 100).rounded() / 100)
            }
        }.reduce(0, +)
        return (raw * 100).rounded() / 100
    }

    /// Somme des équivalents mensuels des séries pas encore passées sur la période (auto + coches manuelles).
    private static func remainingTotal(
        of grouped: [String: [Transaction]],
        prices: RecurringPrices,
        autoPaidIds: Set<UUID>,
        manualPaid: Set<UUID>,
        manualUnpaid: Set<UUID>
    ) -> Double {
        var remaining: Double = 0
        for (_, txs) in grouped {
            guard let first = txs.first, first.recurrenceFrequency != nil else { continue }
            let monthlyEq = ((prices.monthlyAmount(of: first) * 100).rounded() / 100)
            let userSaidPaid = manualPaid.contains(first.id)
            let userSaidUnpaid = manualUnpaid.contains(first.id)
            let effectivePaid = (autoPaidIds.contains(first.id) || userSaidPaid) && !userSaidUnpaid
            if !effectivePaid { remaining += monthlyEq }
        }
        return (remaining * 100).rounded() / 100
    }
}

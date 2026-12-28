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

/// Totaux de l'accueil, tirés de `RecurringCharges` (même calcul que l'écran Charges), sur les comptes courants visibles.
enum DashboardRecurringEngine {
    static func compute(
        allTransactions: [Transaction],
        currentAccountIds: Set<UUID>,
        periodStart: Date,
        periodEnd: Date,
        profileId: UUID? = nil
    ) -> RecurringData {
        let recurring = RecurringCharges(
            transactions: allTransactions,
            accountIds: currentAccountIds,
            periodStart: periodStart,
            periodEnd: periodEnd,
            profileId: profileId
        )
        let marks = ManualChargeMarks.load(profileId: profileId, periodStart: periodStart)
        return RecurringData(
            chargesPerMonth: RecurringCharges.total(recurring.charges),
            remaining: recurring.remaining(of: recurring.charges, marks: marks),
            chargeKeys: recurring.chargeKeys,
            refundsPerMonth: RecurringCharges.total(recurring.refunds),
            refundsRemaining: recurring.remaining(of: recurring.refunds, marks: marks)
        )
    }
}

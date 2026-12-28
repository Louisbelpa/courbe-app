import Foundation

struct DashboardTotals {
    var totalIncome: Double = 0
    var totalExpenses: Double = 0
    var savingsThisPeriod: Double = 0
    var salaryAmountThisPeriod: Double = 0
    var refundAmountThisPeriod: Double = 0
}

enum DashboardTotalsEngine {
    private static func isSavingsCategory(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("pargne")
            || name.localizedCaseInsensitiveContains("livret")
            || name.localizedCaseInsensitiveContains("pea")
    }

    private static func isSalaryCategory(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("salaire")
    }

    /// Montant d'épargne porté par une transaction de dépense
    /// (supporte les transactions ventilées par split).
    private static func savingsContributionAmount(for tx: Transaction) -> Double {
        guard tx.type == .expense, !tx.isHidden else { return 0 }

        if !tx.splitItems.isEmpty {
            return tx.splitItems.reduce(0) { acc, split in
                let catName = split.category?.name ?? ""
                return isSavingsCategory(catName) ? acc + split.amount : acc
            }
        }

        let catName = tx.category?.name ?? ""
        return isSavingsCategory(catName) ? tx.amount : 0
    }

    /// Montant de salaire basé sur la catégorie "Salaire" ou le marquage incomeSource.salary
    /// (supporte les transactions ventilées).
    private static func salaryCategoryAmount(for tx: Transaction) -> Double {
        guard tx.type == .income, !tx.isHidden else { return 0 }
        if tx.incomeSource == .salary { return tx.amount }

        if !tx.splitItems.isEmpty {
            return tx.splitItems.reduce(0) { acc, split in
                let catName = split.category?.name ?? ""
                return isSalaryCategory(catName) ? acc + split.amount : acc
            }
        }

        let catName = tx.category?.name ?? ""
        return isSalaryCategory(catName) ? tx.amount : 0
    }

    static func compute(
        periodTransactions: [Transaction],
        periodStart: Date,
        periodEnd: Date,
        profileId: UUID? = nil
    ) -> DashboardTotals {
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let passed = periodTransactions.filter { $0.date < tomorrow && !$0.isPendingBankBooking }

        var totalIncome: Double = 0
        var totalExpenses: Double = 0
        var epargneDepenses: Double = 0
        var refundAmount: Double = 0
        var salaryTotal: Double = 0

        for tx in passed {
            if tx.type == .expense && !tx.isHidden {
                totalExpenses += tx.amount
                epargneDepenses += savingsContributionAmount(for: tx)
            } else if tx.type == .income && !tx.isHidden {
                if tx.incomeSource == .refund {
                    refundAmount += tx.amount
                }
                if tx.countsAsIncomeInTotals {
                    totalIncome += tx.amount
                }
                salaryTotal += salaryCategoryAmount(for: tx)
            }
        }

        var retraitsLivret: Double = 0
        for tx in periodTransactions where tx.isSavingsWithdrawal(profileId: profileId) {
            retraitsLivret += tx.amount
        }

        var totals = DashboardTotals()
        totals.totalIncome = totalIncome
        totals.totalExpenses = totalExpenses
        totals.savingsThisPeriod = max(0, epargneDepenses - retraitsLivret)
        totals.salaryAmountThisPeriod = salaryTotal
        totals.refundAmountThisPeriod = refundAmount
        return totals
    }
}

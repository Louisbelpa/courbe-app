import XCTest
import SwiftData
@testable import BanquePerso

@MainActor
final class DashboardViewModelTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var vm: DashboardViewModel!

    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Transaction.self, TransactionSplit.self, BanquePerso.Category.self, Account.self,
                FinaryAccount.self, AutoCategorizationRule.self,
                PortfolioSnapshot.self, EpargneSnapshot.self,
                ManualInvestmentAccount.self, ManualInvestmentPosition.self,
                SavingsGoal.self,
            configurations: config
        )
        context = container.mainContext
        vm = DashboardViewModel()
        vm.salaryDay = 1
    }

    override func tearDown() {
        vm = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - normalizedLabelKey

    func testNormalizedLabelKey_RemovesDigitsAndNormalizes() {
        let result = DashboardViewModel.normalizedLabelKey(for: "Netflix 12345 Abo")
        XCTAssertEqual(result, "netflix abo")
    }

    func testNormalizedLabelKey_HandlesDiacritics() {
        let result = DashboardViewModel.normalizedLabelKey(for: "Café Résumé")
        XCTAssertEqual(result, "cafe resume")
    }

    func testNormalizedLabelKey_CollapsesSpaces() {
        let result = DashboardViewModel.normalizedLabelKey(for: "Some   Extra   Spaces")
        XCTAssertEqual(result, "some extra spaces")
    }

    func testNormalizedLabelKey_EmptyString() {
        XCTAssertEqual(DashboardViewModel.normalizedLabelKey(for: ""), "")
    }

    // MARK: - Period computation

    func testSelectedPeriodStart_DefaultIsCurrentMonth() {
        vm.selectedPeriodOffset = 0
        vm.salaryDay = 1
        let start = vm.selectedPeriodStart
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.day, from: start), 1)
    }

    func testSelectedPeriodStart_OffsetMovesBackward() {
        vm.selectedPeriodOffset = 1
        vm.salaryDay = 1
        let start = vm.selectedPeriodStart
        let cal = Calendar.current
        let expected = cal.date(byAdding: .month, value: -1, to: Date().startOfSalaryPeriod(salaryDay: 1))!
        XCTAssertEqual(cal.component(.month, from: start), cal.component(.month, from: expected))
    }

    func testIsCurrentPeriod_TrueWhenOffsetIsZero() {
        vm.selectedPeriodOffset = 0
        XCTAssertTrue(vm.isCurrentPeriod)
    }

    func testIsCurrentPeriod_FalseWhenOffsetIsNonZero() {
        vm.selectedPeriodOffset = 2
        XCTAssertFalse(vm.isCurrentPeriod)
    }

    // MARK: - computeTotals

    func testComputeTotals_WithExpensesAndIncome() {
        let cat = BanquePerso.Category(name: "Courses", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        context.insert(cat)

        let expense = Transaction(amount: 50, date: Date(), type: .expense, category: cat)
        let income = Transaction(amount: 2000, date: Date(), type: .income, incomeSource: .salary)
        context.insert(expense)
        context.insert(income)
        try? context.save()

        let start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let end = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        let totals = vm.computeTotals(periodTransactions: [expense, income], periodStart: start, periodEnd: end)

        XCTAssertEqual(totals.totalExpenses, 50, accuracy: 0.01)
        XCTAssertEqual(totals.totalIncome, 2000, accuracy: 0.01)
    }

    func testComputeTotals_HiddenTransactionsExcluded() {
        let expense = Transaction(amount: 100, date: Date(), type: .expense, isHidden: true)
        context.insert(expense)
        try? context.save()

        let start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let end = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        let totals = vm.computeTotals(periodTransactions: [expense], periodStart: start, periodEnd: end)

        XCTAssertEqual(totals.totalExpenses, 0, accuracy: 0.01)
    }

    func testComputeTotals_RefundsCountedSeparately() {
        let refund = Transaction(amount: 30, date: Date(), type: .income, incomeSource: .refund)
        context.insert(refund)
        try? context.save()

        let start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let end = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        let totals = vm.computeTotals(periodTransactions: [refund], periodStart: start, periodEnd: end)

        XCTAssertEqual(totals.refundAmountThisPeriod, 30, accuracy: 0.01)
    }

    func testComputeTotals_SplitExpenseStillCountedInTotalExpenses() {
        let food = BanquePerso.Category(name: "Alimentation", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        let home = BanquePerso.Category(name: "Maison", icon: "house", colorHex: "#00FF00", sortOrder: 1)
        context.insert(food)
        context.insert(home)

        let tx = Transaction(amount: 120, date: Date(), type: .expense, merchant: "Carrefour")
        tx.splitItems = [
            TransactionSplit(amount: 80, category: food, transaction: tx),
            TransactionSplit(amount: 40, category: home, transaction: tx)
        ]
        context.insert(tx)
        try? context.save()

        let start = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let end = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
        let totals = vm.computeTotals(periodTransactions: [tx], periodStart: start, periodEnd: end)
        XCTAssertEqual(totals.totalExpenses, 120, accuracy: 0.01)
    }

    func testComputeRecurringData_ManualPaidMarksChargeAsPaid() {
        let recurring = Transaction(amount: 50, date: Date(), type: .expense, merchant: "Netflix", isRecurrent: true, recurrenceFrequency: .monthly)
        context.insert(recurring)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let keyDate = Int(periodStart.timeIntervalSince1970)
        let paidKey = ProfileStore.defaultsKey("manualPaidCharges_\(keyDate)")
        UserDefaults.standard.set([recurring.id.uuidString], forKey: paidKey)
        defer { UserDefaults.standard.removeObject(forKey: paidKey) }

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.chargesPerMonth, 50, accuracy: 0.01)
        XCTAssertEqual(data.remaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_ManualUnpaidOverridesAutoPaid() {
        let recurring = Transaction(amount: 40, date: Date(), type: .expense, merchant: "Spotify", isRecurrent: true, recurrenceFrequency: .monthly)
        let paidCandidate = Transaction(amount: 40, date: Date(), type: .expense, merchant: "Spotify")
        context.insert(recurring)
        context.insert(paidCandidate)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let keyDate = Int(periodStart.timeIntervalSince1970)
        let unpaidKey = ProfileStore.defaultsKey("manualUnpaidCharges_\(keyDate)")
        UserDefaults.standard.set([recurring.id.uuidString], forKey: unpaidKey)
        defer { UserDefaults.standard.removeObject(forKey: unpaidKey) }

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.chargesPerMonth, 40, accuracy: 0.01)
        XCTAssertEqual(data.remaining, 40, accuracy: 0.01)
    }

    func testComputeRecurringData_RecurringRefundNotYetReceivedIsExpected() {
        // Remboursement mutuelle reçu le mois dernier, marqué récurrent → attendu sur la période courante.
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let refund = Transaction(amount: 30, date: lastMonth, type: .income, incomeSource: .refund, merchant: "Mutuelle", isRecurrent: true, recurrenceFrequency: .monthly)
        let charge = Transaction(amount: 50, date: lastMonth, type: .expense, merchant: "Netflix", isRecurrent: true, recurrenceFrequency: .monthly)
        context.insert(refund)
        context.insert(charge)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.chargesPerMonth, 50, accuracy: 0.01)
        XCTAssertEqual(data.remaining, 50, accuracy: 0.01)
        XCTAssertEqual(data.refundsPerMonth, 30, accuracy: 0.01)
        XCTAssertEqual(data.refundsRemaining, 30, accuracy: 0.01)
    }

    func testComputeRecurringData_RecurringRefundReceivedInPeriodIsNotExpected() {
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let refund = Transaction(amount: 30, date: lastMonth, type: .income, incomeSource: .refund, merchant: "Mutuelle", isRecurrent: true, recurrenceFrequency: .monthly)
        let received = Transaction(amount: 30, date: Date(), type: .income, merchant: "Mutuelle")
        context.insert(refund)
        context.insert(received)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.refundsPerMonth, 30, accuracy: 0.01)
        XCTAssertEqual(data.refundsRemaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_RecurringSalaryIsNotCountedAsRefund() {
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let salary = Transaction(amount: 2500, date: lastMonth, type: .income, incomeSource: .salary, merchant: "Employeur", isRecurrent: true, recurrenceFrequency: .monthly)
        context.insert(salary)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.refundsPerMonth, 0, accuracy: 0.01)
        XCTAssertEqual(data.refundsRemaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_VariableRefund_ExpectedIsAverageAndSmallTransferIgnored() {
        let cal = Calendar.current
        let lastMonth = cal.date(byAdding: .month, value: -1, to: Date())!
        let twoMonthsAgo = cal.date(byAdding: .month, value: -2, to: Date())!
        // Part de loyer + dépenses partagées : montant différent chaque mois.
        let refund = Transaction(amount: 700, date: lastMonth, type: .income, incomeSource: .refund, merchant: "Marie Dupont", isRecurrent: true, recurrenceFrequency: .monthly)
        let previous = Transaction(amount: 650, date: twoMonthsAgo, type: .income, merchant: "Marie Dupont")
        let smallTransfer = Transaction(amount: 20, date: Date(), type: .income, merchant: "Marie Dupont")
        context.insert(refund)
        context.insert(previous)
        context.insert(smallTransfer)
        try? context.save()
        VariableRefundStore.setVariable(true, for: refund)
        defer { VariableRefundStore.setVariable(false, for: refund) }

        let periodStart = cal.startOfDay(for: Date())
        let periodEnd = cal.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        // Moyenne des virements ≥ 50 % du montant habituel (700, 650) ; le virement de 20 € ne compte pas.
        XCTAssertEqual(data.refundsPerMonth, 675, accuracy: 0.01)
        XCTAssertEqual(data.refundsRemaining, 675, accuracy: 0.01)
    }

    func testComputeRecurringData_VariableRefund_ReceivedWithDifferentAmount() {
        let cal = Calendar.current
        let lastMonth = cal.date(byAdding: .month, value: -1, to: Date())!
        let refund = Transaction(amount: 700, date: lastMonth, type: .income, incomeSource: .refund, merchant: "Marie Dupont", isRecurrent: true, recurrenceFrequency: .monthly)
        let received = Transaction(amount: 760, date: Date(), type: .income, merchant: "Marie Dupont")
        context.insert(refund)
        context.insert(received)
        try? context.save()
        VariableRefundStore.setVariable(true, for: refund)
        defer { VariableRefundStore.setVariable(false, for: refund) }

        let periodStart = cal.startOfDay(for: Date())
        let periodEnd = cal.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        XCTAssertEqual(data.refundsRemaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_PlannedRefund_ExpectedThenReceived() {
        let planned = PlannedRefund(label: "Mutuelle Nova", amount: 45, frequency: .monthly)
        PlannedRefundStore.save(planned)
        defer { PlannedRefundStore.remove(id: planned.id) }

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let compute = {
            self.vm.computeRecurringData(context: self.context, currentAccountIds: [], periodStart: periodStart, periodEnd: periodEnd)
        }

        // Aucun virement encore : attendu, et compté dans les remboursements mensuels.
        XCTAssertEqual(compute().refundsRemaining, 45, accuracy: 0.01)
        XCTAssertEqual(compute().refundsPerMonth, 45, accuracy: 0.01)

        // Le virement arrive : reçu.
        context.insert(Transaction(amount: 45, date: Date(), type: .income, merchant: "VIR MUTUELLE NOVA"))
        try? context.save()
        XCTAssertEqual(compute().refundsRemaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_PlannedRefund_SameIssuerCountedSeparately() {
        let planned = PlannedRefund(label: "Sophie Bernard", amount: 121, frequency: .monthly)
        PlannedRefundStore.save(planned)
        defer { PlannedRefundStore.remove(id: planned.id) }
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        context.insert(Transaction(amount: 60, date: lastMonth, type: .income, incomeSource: .refund, merchant: "ML BERNARD SOPHIE", isRecurrent: true, recurrenceFrequency: .monthly))
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let data = vm.computeRecurringData(context: context, currentAccountIds: [], periodStart: periodStart, periodEnd: periodEnd)
        // Deux remboursements distincts du même émetteur.
        XCTAssertEqual(data.refundsPerMonth, 181, accuracy: 0.01)
        XCTAssertEqual(data.refundsRemaining, 181, accuracy: 0.01)
    }

    func testComputeRecurringData_SingleTransferCoversTwoRefundsOfSameIssuer() {
        let planned = PlannedRefund(label: "Sophie Bernard", amount: 121, frequency: .monthly)
        PlannedRefundStore.save(planned)
        defer { PlannedRefundStore.remove(id: planned.id) }
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        context.insert(Transaction(amount: 60, date: lastMonth, type: .income, incomeSource: .refund, merchant: "ML BERNARD SOPHIE", isRecurrent: true, recurrenceFrequency: .monthly))
        context.insert(Transaction(amount: 181, date: Date(), type: .income, merchant: "VIR ML BERNARD SOPHIE"))
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let data = vm.computeRecurringData(context: context, currentAccountIds: [], periodStart: periodStart, periodEnd: periodEnd)
        XCTAssertEqual(data.refundsRemaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_EndedChargeNotCounted() {
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let charge = Transaction(amount: 30, date: lastMonth, type: .expense, merchant: "Salle de sport", isRecurrent: true, recurrenceFrequency: .monthly)
        context.insert(charge)
        try? context.save()
        RecurrenceEndStore.setEndDate(lastMonth, for: charge)
        defer { RecurrenceEndStore.setEndDate(nil, for: charge) }

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!
        let data = vm.computeRecurringData(context: context, currentAccountIds: [], periodStart: periodStart, periodEnd: periodEnd)
        XCTAssertEqual(data.chargesPerMonth, 0, accuracy: 0.01)
        XCTAssertEqual(data.remaining, 0, accuracy: 0.01)
    }

    func testComputeRecurringData_FixedRefund_DifferentAmountNotReceived() {
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let refund = Transaction(amount: 700, date: lastMonth, type: .income, incomeSource: .refund, merchant: "Marie Dupont", isRecurrent: true, recurrenceFrequency: .monthly)
        let received = Transaction(amount: 760, date: Date(), type: .income, merchant: "Marie Dupont")
        context.insert(refund)
        context.insert(received)
        try? context.save()

        let periodStart = Calendar.current.startOfDay(for: Date())
        let periodEnd = Calendar.current.date(byAdding: .month, value: 1, to: periodStart)!

        let data = vm.computeRecurringData(
            context: context,
            currentAccountIds: [],
            periodStart: periodStart,
            periodEnd: periodEnd
        )
        // Sans « Montant variable », le rapprochement reste à ±2 %.
        XCTAssertEqual(data.refundsRemaining, 700, accuracy: 0.01)
    }

    // MARK: - Derived caches

    func testRefreshDerivedCaches_SeparatesCurrentAndSavings() {
        let checking = Account(id: UUID(), name: "Courant", balance: 1500, isSavings: false, sortOrder: 0, iconName: "building.columns")
        let savings = Account(id: UUID(), name: "Livret A", balance: 5000, isSavings: true, sortOrder: 1, iconName: "leaf")
        savings.showInEpargneSection = true
        context.insert(checking)
        context.insert(savings)
        try? context.save()

        vm.refreshDerivedCaches(accounts: [checking, savings], categories: [], context: context)

        XCTAssertEqual(vm.derived.currentAccounts.count, 1)
        XCTAssertEqual(vm.derived.savingsAccounts.count, 1)
        XCTAssertEqual(vm.derived.currentAccountBalance, 1500, accuracy: 0.01)
    }

    func testRefreshDerivedCaches_HiddenAccountsExcluded() {
        let hidden = Account(id: UUID(), name: "Hidden", balance: 999, isSavings: false, sortOrder: 0, iconName: "eye.slash")
        hidden.isHidden = true
        context.insert(hidden)
        try? context.save()

        vm.refreshDerivedCaches(accounts: [hidden], categories: [], context: context)

        XCTAssertEqual(vm.derived.currentAccounts.count, 0)
        XCTAssertEqual(vm.derived.currentAccountBalance, 0, accuracy: 0.01)
    }

    /// `bankBalanceForProjected` doit suivre la même base que l’affichage carte / solde à venir (API → liés → courants).
    func testBankBalanceForProjected_MatchesDisplayedBankBalanceForCalculations() {
        let manual = Account(id: UUID(), name: "Manuel", balance: 100, isSavings: false, sortOrder: 0, iconName: "banknote")
        let linked = Account(
            id: UUID(),
            name: "Courant EB",
            balance: 900,
            isSavings: false,
            sortOrder: 1,
            iconName: "building.columns",
            finaryAccountId: "eb_test_uid"
        )
        context.insert(manual)
        context.insert(linked)
        try? context.save()

        vm.refreshDerivedCaches(accounts: [manual, linked], categories: [], context: context)

        XCTAssertEqual(vm.displayedBankBalanceForCalculations, vm.bankBalanceForProjected, accuracy: 0.01)
        XCTAssertEqual(vm.bankBalanceForProjected, vm.derived.linkedAccountsBalance, accuracy: 0.01)
    }

    // MARK: - Balance computation

    func testTotalEpargne_ComputesFromSavingsAccounts() {
        let savings = Account(id: UUID(), name: "Livret A", balance: 3000, isSavings: true, sortOrder: 0, iconName: "leaf")
        savings.showInEpargneSection = true
        context.insert(savings)
        try? context.save()

        vm.refreshDerivedCaches(accounts: [savings], categories: [], context: context)

        XCTAssertEqual(vm.totalEpargne, 3000, accuracy: 0.01)
    }

    func testBalance_IsIncommeMinusExpenses() {
        vm.periodTotals = DashboardViewModel.PeriodTotalsCache(
            totalIncome: 2500,
            totalExpenses: 800,
            savingsThisPeriod: 0,
            salaryAmountThisPeriod: 2500,
            refundAmountThisPeriod: 0
        )

        XCTAssertEqual(vm.balance, 1700, accuracy: 0.01)
    }

    // MARK: - resetAllData

    func testResetAllData_ClearsEverything() {
        vm.periodTotals.totalIncome = 999
        vm.derived.currentAccountBalance = 999
        vm.periodTransactions = [Transaction(amount: 50, type: .expense)]

        vm.resetAllData()

        XCTAssertEqual(vm.periodTotals.totalIncome, 0)
        XCTAssertEqual(vm.derived.currentAccountBalance, 0)
        XCTAssertTrue(vm.periodTransactions.isEmpty)
    }

    // MARK: - SwiftData fetchPeriodTransactions (#15 — tests couche SwiftData)

    func testFetchPeriodTransactions_ReturnsTransactionsInRange() throws {
        let now = Date()
        let periodStart = Calendar.current.date(byAdding: .day, value: -15, to: now)!
        let periodEnd   = Calendar.current.date(byAdding: .day, value: 15, to: now)!
        let outside     = Calendar.current.date(byAdding: .day, value: -30, to: now)!

        let inside = Transaction(amount: 100, date: now, type: .expense)
        let out    = Transaction(amount: 200, date: outside, type: .expense)
        context.insert(inside)
        context.insert(out)
        try context.save()

        let results = vm.fetchPeriodTransactions(context: context, start: periodStart, end: periodEnd)
        XCTAssertTrue(results.contains { $0.id == inside.id }, "Transaction dans la période attendue")
        XCTAssertFalse(results.contains { $0.id == out.id }, "Transaction hors période non attendue")
    }

    func testFetchPeriodTransactions_IncludesHiddenForLists() throws {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -5, to: now)!
        let end   = Calendar.current.date(byAdding: .day, value: 5, to: now)!

        let visible = Transaction(amount: 50, date: now, type: .expense, isHidden: false)
        let hidden  = Transaction(amount: 75, date: now, type: .expense, isHidden: true)
        context.insert(visible)
        context.insert(hidden)
        try context.save()

        let results = vm.fetchPeriodTransactions(context: context, start: start, end: end)
        XCTAssertTrue(results.contains { $0.id == visible.id })
        XCTAssertTrue(results.contains { $0.id == hidden.id })
    }

    func testFetchPeriodTransactions_TruncationFlagWhenLimitReached() throws {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -5, to: now)!
        let end   = Calendar.current.date(byAdding: .day, value: 5, to: now)!

        // On insère exactement 3 transactions — bien moins que FetchLimits.periodTransactions
        for i in 0..<3 {
            let tx = Transaction(amount: Double(i + 1), date: now, type: .expense)
            context.insert(tx)
        }
        try context.save()

        _ = vm.fetchPeriodTransactions(context: context, start: start, end: end)
        XCTAssertFalse(vm.periodTransactionsTruncated, "Avec seulement 3 transactions, pas de troncature")
    }

    func testFetchPeriodTransactions_SortedDescending() throws {
        let now  = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now)!
        let start = Calendar.current.date(byAdding: .day, value: -5, to: now)!
        let end   = Calendar.current.date(byAdding: .day, value: 5, to: now)!

        let old  = Transaction(amount: 10, date: yesterday, type: .expense)
        let recent = Transaction(amount: 20, date: now, type: .expense)
        context.insert(old)
        context.insert(recent)
        try context.save()

        let results = vm.fetchPeriodTransactions(context: context, start: start, end: end)
        XCTAssertGreaterThanOrEqual(results.count, 2)
        XCTAssertGreaterThanOrEqual(results[0].date, results[1].date, "Tri descendant attendu")
    }

    // MARK: - SalaryDetection + SwiftData (#15)

    func testRefreshSalaryDates_SetsFailureFlagWhenNoSalary() {
        // Sans aucune transaction de salaire, hasSalaryDetectionFailure doit être true
        vm.refreshSalaryDates(
            context: context,
            salaryDay: 1,
            defaultsProfileId: ProfileStore.shared.activeProfile.id
        )
        XCTAssertTrue(vm.hasSalaryDetectionFailure, "Pas de salaire → flag doit être true")
    }

    func testRefreshSalaryDates_ClearsFlagWhenSalaryFound() throws {
        // Insérer une transaction salaire récente
        let salary = Transaction(
            amount: 2500,
            date: Calendar.current.date(byAdding: .day, value: -5, to: Date())!,
            type: .income,
            incomeSource: .salary
        )
        context.insert(salary)
        try context.save()

        vm.refreshSalaryDates(
            context: context,
            salaryDay: 1,
            defaultsProfileId: ProfileStore.shared.activeProfile.id
        )
        XCTAssertFalse(vm.hasSalaryDetectionFailure, "Avec un salaire détecté → flag doit être false")
    }

    // MARK: - Solde après charges : cohérence solde ↔ opérations

    /// Une charge importée ou comptabilisée hors de l'écran (tâche de fond) doit sortir des charges restantes,
    /// même si la synchro n'annonce aucune « nouvelle » opération.
    func testLoadPeriodTransactions_RecomputesRemainingWithoutNewTransactionsFlag() throws {
        let account = Account(name: "Courant")
        context.insert(account)
        let lastPeriod = Calendar.current.date(byAdding: .day, value: -40, to: Date())!
        context.insert(Transaction(amount: 50, date: lastPeriod, type: .expense, merchant: "Netflix",
                                   isRecurrent: true, recurrenceFrequency: .monthly, account: account))
        try context.save()

        vm.activeProfileId = UUID()
        let load = { (hadNew: Bool) in
            self.vm.loadPeriodTransactions(context: self.context, accounts: [account], categories: [],
                                           defaultsProfileId: UUID(), hadNewTransactions: hadNew)
        }
        load(true)
        XCTAssertEqual(vm.recurringRemainingInPeriod, 50, accuracy: 0.01)

        let debit = Transaction(amount: 50, date: Date(), type: .expense, merchant: "Netflix", account: account)
        context.insert(debit)
        try context.save()
        load(false)
        XCTAssertEqual(vm.recurringRemainingInPeriod, 0, accuracy: 0.01, "Charge débitée : ne doit plus être déduite")

        // Même nombre d'opérations, mais l'une est masquée : la charge redevient attendue.
        debit.isHidden = true
        load(false)
        XCTAssertEqual(vm.recurringRemainingInPeriod, 50, accuracy: 0.01)
    }

    /// Toutes les pages d'accueil calculent en même temps : chacune doit lire les réglages de son profil, pas du profil actif.
    func testComputeRecurringData_UsesOwnProfileSettings() throws {
        let otherProfile = UUID()
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        let charge = Transaction(amount: 20, date: lastMonth, type: .expense, merchant: "Salle de sport",
                                 isRecurrent: true, recurrenceFrequency: .monthly)
        context.insert(charge)
        try context.save()

        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .month, value: 1, to: start)!
        RecurrenceEndStore.setEndDate(lastMonth, for: charge) // terminée… sur le profil actif seulement
        defer { RecurrenceEndStore.setEndDate(nil, for: charge) }

        vm.activeProfileId = otherProfile
        let data = vm.computeRecurringData(context: context, currentAccountIds: [], periodStart: start, periodEnd: end)
        XCTAssertEqual(data.remaining, 20, accuracy: 0.01)
    }

    func testBalanceAheadOfTransactions() {
        let prefs = ProfilePreferencesStore(profileId: UUID())
        XCTAssertFalse(prefs.isBalanceAheadOfTransactions(100), "Aucune référence : pas de synchro forcée")
        prefs.balanceAtLastTransactionSync = 100
        XCTAssertFalse(prefs.isBalanceAheadOfTransactions(100))
        XCTAssertTrue(prefs.isBalanceAheadOfTransactions(87.5), "Un débit est passé sans son opération")
        prefs.balanceAtLastTransactionSync = nil
        XCTAssertFalse(prefs.isBalanceAheadOfTransactions(87.5))
    }

    // MARK: - Détection salaire

    func testBuildSalaryPatterns_SingleWordLabelDoesNotCrash() {
        let salary = Transaction(amount: 2500, date: Date(), type: .income, incomeSource: .salary, merchant: "Salaire")
        XCTAssertTrue(SalaryDetection.buildSalaryPatterns(from: [salary], defaultsProfileId: UUID()).isEmpty)
    }

    // MARK: - Normalisation des libellés

    func testNormalizeLabel() {
        XCTAssertEqual(RecurringChargeMatching.normalizeLabel("  CARTE 12/06 Café*Crème  CB*1234 "), "carte cafe creme cb")
        XCTAssertEqual(RecurringChargeMatching.normalizeLabel("AB12CD"), "abcd")
        XCTAssertEqual(RecurringChargeMatching.normalizeLabel("1234 / 56"), "")
    }

    // MARK: - Pastille « nouvelles opérations »

    private func badgeEntry(_ label: String, _ cents: Int, daysAgo: Int = 0, pending: Bool = false) -> NewTransactionBadge.Entry {
        NewTransactionBadge.Entry(
            date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!,
            cents: cents,
            isCredit: false,
            label: RecurringChargeMatching.normalizeLabel(label),
            isPending: pending
        )
    }

    func testBadge_PendingThenBookedIsAnnouncedOnce() {
        let first = NewTransactionBadge.merge([badgeEntry("NETFLIX.COM", 1399, daysAgo: 2, pending: true)], into: [], now: Date())
        XCTAssertEqual(first.newCount, 1)
        // Boursorama : autre libellé et autre date au débit définitif.
        let second = NewTransactionBadge.merge([badgeEntry("CARTE 12/06 PAYPAL", 1399)], into: first.journal, now: Date())
        XCTAssertEqual(second.newCount, 0)
        // La banque renvoie encore l'ancienne version « en attente », puis à nouveau la version débitée.
        let third = NewTransactionBadge.merge([badgeEntry("NETFLIX.COM", 1399, daysAgo: 2, pending: true)], into: second.journal, now: Date())
        XCTAssertEqual(third.newCount, 0)
        let fourth = NewTransactionBadge.merge([badgeEntry("CARTE 12/06 PAYPAL", 1399)], into: third.journal, now: Date())
        XCTAssertEqual(fourth.newCount, 0)
        XCTAssertEqual(fourth.journal.count, 2)
    }

    func testBadge_SameShopSameAmountLaterIsNew() {
        let first = NewTransactionBadge.merge([badgeEntry("BOULANGERIE", 250, daysAgo: 3, pending: true)], into: [], now: Date())
        let booked = NewTransactionBadge.merge([badgeEntry("BOULANGERIE", 250, daysAgo: 3)], into: first.journal, now: Date())
        let next = NewTransactionBadge.merge([badgeEntry("BOULANGERIE", 250, pending: true)], into: booked.journal, now: Date())
        XCTAssertEqual(next.newCount, 1)
    }

    func testBadge_ReimportedDuplicateIsNotAnnouncedAgain() {
        let operation = badgeEntry("CARREFOUR CITY", 2310, daysAgo: 1)
        let first = NewTransactionBadge.merge([operation], into: [], now: Date())
        let second = NewTransactionBadge.merge([operation], into: first.journal, now: Date())
        XCTAssertEqual(second.newCount, 0)
        XCTAssertEqual(second.journal.count, 1)
    }

    func testBadge_GenuinelyNewOperationsAreAnnounced() {
        let journal = NewTransactionBadge.merge([badgeEntry("NETFLIX", 1399, daysAgo: 31)], into: [], now: Date()).journal
        let result = NewTransactionBadge.merge(
            [
                badgeEntry("NETFLIX", 1399),            // échéance du mois suivant
                badgeEntry("BOULANGERIE", 250),         // deux achats identiques reçus ensemble
                badgeEntry("BOULANGERIE", 250),
                badgeEntry("VIEIL ACHAT", 999, daysAgo: 40) // historique : pas une nouveauté
            ],
            into: journal,
            now: Date()
        )
        XCTAssertEqual(result.newCount, 3)
    }

    // MARK: - Solde total multi-comptes

    func testTotalBalance_SilentAccountKeepsLastKnownValue() {
        let total = EnableBankingService.totalBalance(
            readings: [(uid: "courant", value: 1200), (uid: "carte", value: nil)],
            lastKnown: ["courant": 900, "carte": -80]
        )
        XCTAssertEqual(total, 1120, accuracy: 0.001)
    }
}

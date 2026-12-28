import XCTest
import SwiftData
@testable import BanquePerso

@MainActor
final class DashboardCarryOverStoreTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var store: DashboardCarryOverStore!
    private var profileId: UUID!

    override func setUp() {
        super.setUp()
        container = try! ModelContainer(
            for: Transaction.self, TransactionSplit.self, BanquePerso.Category.self, Account.self,
                FinaryAccount.self, AutoCategorizationRule.self,
                PortfolioSnapshot.self, EpargneSnapshot.self,
                ManualInvestmentAccount.self, ManualInvestmentPosition.self, SavingsGoal.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        store = DashboardCarryOverStore()
        // UUID unique par test pour isoler les clés UserDefaults
        profileId = UUID()
    }

    override func tearDown() {
        DashboardCarryOverStore.clearPersisted(for: profileId)
        BankBalanceJournal.clear(profileId: profileId)
        store = nil
        context = nil
        container = nil
        profileId = nil
        super.tearDown()
    }

    // MARK: - Guard isCurrentPeriod

    func testRefresh_NonCurrentPeriod_DoesNothing() {
        let periodStart = Calendar.current.startOfDay(for: Date())
        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: false,
            selectedPeriodStart: periodStart,
            currentBalance: 2000,
            currentAccounts: []
        )
        XCTAssertNil(store.amount, "Non-current period should not compute carry-over")
        XCTAssertNil(store.periodStart)
    }

    // MARK: - Formule carry-over

    func testRefresh_NoTransactions_CarryOverEqualsBalance() {
        // Sans transactions : salaire=0, netOther=0 → carryOver = currentBalance
        let periodStart = Calendar.current.startOfDay(for: Date())
        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 1500,
            currentAccounts: []
        )
        XCTAssertEqual(store.amount ?? 0, 1500, accuracy: 0.01)
    }

    func testRefresh_WithSalaryInWindow_SubtractedFromCarryOver() {
        // Salaire de 2000 le jour J (dans la fenêtre 5j) → carryOver = balance - salaire - netOther
        let periodStart = Calendar.current.startOfDay(for: Date())
        let account = Account(id: UUID(), name: "Courant", balance: 3000, sortOrder: 0)
        context.insert(account)

        let salaryTx = Transaction(amount: 2000, date: periodStart, type: .income, incomeSource: .salary)
        salaryTx.account = account
        context.insert(salaryTx)
        try? context.save()

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 3000,
            currentAccounts: [account]
        )

        // carryOver = 3000 - 2000 (salary) - netOther
        // netOther = salaryTx amount (income, non-excluded) = 2000 → mais salaryTx EST dans excludedIds
        // → netOther des transactions NON-salary = 0
        // → carryOver = 3000 - 2000 - 0 = 1000
        XCTAssertEqual(store.amount ?? 0, 1000, accuracy: 0.01)
        XCTAssertEqual(store.detectedSalaryAtStart, 2000, accuracy: 0.01)
    }

    func testRefresh_SalaryOutside5DayWindow_NotDetected() {
        // Salaire le jour J+6 : hors fenêtre detectSalaryAtStart → non soustrait du carry-over
        let periodStart = Calendar.current.startOfDay(for: Date())
        let account = Account(id: UUID(), name: "Courant", balance: 2000, sortOrder: 0)
        context.insert(account)

        let salaryDate = Calendar.current.date(byAdding: .day, value: 6, to: periodStart)!
        let salaryTx = Transaction(amount: 1800, date: salaryDate, type: .income, incomeSource: .salary)
        salaryTx.account = account
        context.insert(salaryTx)
        try? context.save()

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 2000,
            currentAccounts: [account]
        )

        XCTAssertEqual(store.detectedSalaryAtStart, 0, accuracy: 0.01,
                       "Salary on day 6 should be outside the 5-day detection window")
    }

    func testRefresh_WithExpense_ExpenseReducesNetOther() {
        // Dépense de 300 cette période, pas de salaire
        // netOther = -300 → carryOver = balance - 0 (salary) - (-300) = balance + 300
        let periodStart = Calendar.current.startOfDay(for: Date())
        let account = Account(id: UUID(), name: "Courant", balance: 700, sortOrder: 0)
        context.insert(account)

        let expense = Transaction(amount: 300, date: periodStart, type: .expense)
        expense.account = account
        context.insert(expense)
        try? context.save()

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 700,
            currentAccounts: [account]
        )

        // netOther = -300 → carryOver = 700 - 0 - (-300) = 1000
        XCTAssertEqual(store.amount ?? 0, 1000, accuracy: 0.01)
    }

    func testRefresh_RefundNotCountedAsSalary() {
        // Un remboursement (incomeSource == .refund) ne doit pas être détecté comme salaire
        let periodStart = Calendar.current.startOfDay(for: Date())
        let account = Account(id: UUID(), name: "Courant", balance: 500, sortOrder: 0)
        context.insert(account)

        let refund = Transaction(amount: 200, date: periodStart, type: .income, incomeSource: .refund)
        refund.account = account
        context.insert(refund)
        try? context.save()

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 500,
            currentAccounts: [account]
        )

        XCTAssertEqual(store.detectedSalaryAtStart, 0, accuracy: 0.01,
                       "Refund should not be counted as salary")
    }

    // MARK: - Recalcul (jamais figé)

    func testRefresh_RecomputesWithNewBalance() {
        let periodStart = Calendar.current.startOfDay(for: Date())
        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 1234,
            currentAccounts: []
        )

        // Le solde réel arrive après le cache : le reliquat doit suivre.
        let store2 = DashboardCarryOverStore()
        store2.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: periodStart,
            currentBalance: 9999,
            currentAccounts: []
        )

        XCTAssertEqual(store2.amount ?? 0, 9999, accuracy: 0.01)
    }

    func testRefresh_PastPeriodsRecomputedRetroactively() {
        let cal = Calendar.current
        let currentStart = cal.startOfDay(for: Date())
        let previousStart = cal.date(byAdding: .month, value: -1, to: currentStart)!
        let account = Account(id: UUID(), name: "Courant", balance: 0, sortOrder: 0)
        context.insert(account)

        // Période précédente : salaire 2500 puis 2000 de dépenses ; période courante : salaire 2500.
        let operations: [(Date, Double, TransactionType)] = [
            (previousStart, 2500, .income),
            (cal.date(byAdding: .day, value: 10, to: previousStart)!, 2000, .expense),
            (currentStart, 2500, .income)
        ]
        for (date, amount, type) in operations {
            let tx = Transaction(amount: amount, date: date, type: type, incomeSource: type == .income ? .salary : nil)
            tx.account = account
            context.insert(tx)
        }
        try? context.save()

        // Ancienne valeur figée fausse (≈ −salaire).
        DashboardCarryOverStore.mergeHistory(periodStart: previousStart, amount: -2500, profileId: profileId)

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: currentStart,
            recentPeriodStarts: [previousStart],
            currentBalance: 3500,
            currentAccounts: [account]
        )

        let history = DashboardCarryOverStore.history(for: profileId)
        // Courante : 3500 − 2500 = 1000 restait avant le salaire.
        XCTAssertEqual(history[String(Int(currentStart.timeIntervalSince1970))] ?? 0, 1000, accuracy: 0.01)
        // Précédente : 3500 − (2500 − 2000 + 2500) = 500, l'ancienne valeur est remplacée.
        XCTAssertEqual(history[String(Int(previousStart.timeIntervalSince1970))] ?? 0, 500, accuracy: 0.01)
        let detail = DashboardCarryOverStore.breakdowns(for: profileId)[String(Int(previousStart.timeIntervalSince1970))]
        XCTAssertEqual(detail?.detectedSalary ?? 0, 2500, accuracy: 0.01)
    }

    // MARK: - Relevés du solde (journal)

    private func endOfDay(_ day: Date) -> Date {
        Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Calendar.current.startOfDay(for: day))!
    }

    func testRefresh_UsesBalanceRecordedOnEveOfSalary_IgnoringOperations() {
        let cal = Calendar.current
        let currentStart = cal.startOfDay(for: Date())
        let previousStart = cal.date(byAdding: .month, value: -1, to: currentStart)!
        let account = Account(id: UUID(), name: "Courant", balance: 0, sortOrder: 0)
        context.insert(account)
        // Opérations incomplètes / avances pour des amis : ne doivent pas compter, le relevé fait foi.
        let operations: [(Date, Double, TransactionType)] = [
            (previousStart, 2500, .income),
            (cal.date(byAdding: .day, value: 5, to: previousStart)!, 400, .expense),
            (currentStart, 2500, .income)
        ]
        for (date, amount, type) in operations {
            let tx = Transaction(amount: amount, date: date, type: type, incomeSource: type == .income ? .salary : nil)
            tx.account = account
            context.insert(tx)
        }
        try? context.save()

        BankBalanceJournal.record(777, at: endOfDay(cal.date(byAdding: .day, value: -1, to: previousStart)!), profileId: profileId)
        BankBalanceJournal.record(1234, at: endOfDay(cal.date(byAdding: .day, value: -1, to: currentStart)!), profileId: profileId)

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: currentStart,
            recentPeriodStarts: [previousStart],
            currentBalance: 99999,
            currentAccounts: [account]
        )

        let history = DashboardCarryOverStore.history(for: profileId)
        let details = DashboardCarryOverStore.breakdowns(for: profileId)
        let prevKey = String(Int(previousStart.timeIntervalSince1970))
        XCTAssertEqual(history[prevKey] ?? 0, 777, accuracy: 0.01)
        XCTAssertEqual(details[prevKey]?.isEstimated, false)
        XCTAssertEqual(store.amount ?? 0, 1234, accuracy: 0.01)
    }

    func testRefresh_RecordBeforeSalary_AddsOperationsInBetween() {
        let cal = Calendar.current
        let currentStart = cal.startOfDay(for: Date())
        let account = Account(id: UUID(), name: "Courant", balance: 0, sortOrder: 0)
        context.insert(account)
        let expense = Transaction(amount: 100, date: cal.date(byAdding: .day, value: -2, to: currentStart)!, type: .expense)
        expense.account = account
        context.insert(expense)
        let salary = Transaction(amount: 2500, date: currentStart, type: .income, incomeSource: .salary)
        salary.account = account
        context.insert(salary)
        try? context.save()

        BankBalanceJournal.record(1000, at: endOfDay(cal.date(byAdding: .day, value: -3, to: currentStart)!), profileId: profileId)

        store.refresh(
            context: context,
            defaultsProfileId: profileId,
            profileId: profileId,
            isCurrentPeriod: true,
            selectedPeriodStart: currentStart,
            currentBalance: 3400,
            currentAccounts: [account]
        )

        // 1000 relevés il y a 3 jours − 100 dépensés avant le salaire.
        XCTAssertEqual(store.amount ?? 0, 900, accuracy: 0.01)
    }

    func testJournal_SkipsUnchangedBalanceWithinSixHours() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        BankBalanceJournal.record(500, at: t0, profileId: profileId)
        BankBalanceJournal.record(500, at: t0.addingTimeInterval(3600), profileId: profileId)
        BankBalanceJournal.record(480, at: t0.addingTimeInterval(7200), profileId: profileId)
        BankBalanceJournal.record(480, at: t0.addingTimeInterval(7 * 3600 + 7200), profileId: profileId)
        XCTAssertEqual(BankBalanceJournal.entries(profileId: profileId).map(\.balance), [500, 480, 480])
    }

    // MARK: - Snapshot roundtrip

    func testSnapshot_CaptureRestore_Roundtrip() {
        store.periodStart = Date()
        store.amount = 456.78
        store.detectedSalaryAtStart = 2000
        store.rawBalanceAtComputation = 3000
        store.netOtherSinceStart = -543.22

        let snap = store.captureSnapshot()

        let store2 = DashboardCarryOverStore()
        store2.restoreSnapshot(snap)

        XCTAssertEqual(store2.amount ?? 0, 456.78, accuracy: 0.01)
        XCTAssertEqual(store2.detectedSalaryAtStart, 2000, accuracy: 0.01)
        XCTAssertEqual(store2.rawBalanceAtComputation, 3000, accuracy: 0.01)
        XCTAssertEqual(store2.netOtherSinceStart, -543.22, accuracy: 0.01)
    }

    // MARK: - Reset

    func testReset_ClearsAllFields() {
        store.periodStart = Date()
        store.amount = 500
        store.detectedSalaryAtStart = 2000
        store.rawBalanceAtComputation = 3000
        store.netOtherSinceStart = 100

        store.reset()

        XCTAssertNil(store.periodStart)
        XCTAssertNil(store.amount)
        XCTAssertEqual(store.detectedSalaryAtStart, 0, accuracy: 0.01)
        XCTAssertEqual(store.rawBalanceAtComputation, 0, accuracy: 0.01)
        XCTAssertEqual(store.netOtherSinceStart, 0, accuracy: 0.01)
    }

    // MARK: - Historique

    func testMergeHistory_StoresEntry() {
        let periodStart = Calendar.current.startOfDay(for: Date())
        DashboardCarryOverStore.mergeHistory(periodStart: periodStart, amount: 750, profileId: profileId)

        let history = DashboardCarryOverStore.history(for: profileId)
        XCTAssertEqual(history.values.first ?? 0, 750, accuracy: 0.01)
    }

    func testMergeHistory_PrunesAt48Entries() {
        let cal = Calendar.current
        let base = cal.startOfDay(for: Date())

        // Insérer 50 entrées
        for i in 0..<50 {
            let d = cal.date(byAdding: .month, value: -i, to: base)!
            DashboardCarryOverStore.mergeHistory(periodStart: d, amount: Double(i), profileId: profileId)
        }

        let history = DashboardCarryOverStore.history(for: profileId)
        XCTAssertLessThanOrEqual(history.count, 48, "History should be pruned to 48 entries max")
    }

    func testClearPersisted_RemovesAllKeys() {
        let periodStart = Calendar.current.startOfDay(for: Date())
        DashboardCarryOverStore.mergeHistory(periodStart: periodStart, amount: 100, profileId: profileId)

        DashboardCarryOverStore.clearPersisted(for: profileId)

        let history = DashboardCarryOverStore.history(for: profileId)
        XCTAssertTrue(history.isEmpty, "clearPersisted should remove history")
    }

    // MARK: - Relevé le plus proche (recherche binaire)

    func testNearestAnchorIndex_MatchesLinearScan() {
        let cal = Calendar.current
        let base = cal.startOfDay(for: Date())
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: base)! }
        // Plusieurs relevés le même jour, des trous, des relevés avant et après la veille du salaire.
        let anchorDays = [0, 0, 3, 7, 7, 7, 12, 20, 20, 31].map(day)
        for salaryOffset in -5...40 {
            let salaryDay = day(salaryOffset)
            let distances = anchorDays.map { DashboardCarryOverStore.anchorDistanceDays(anchor: $0, salaryDay: salaryDay) }
            let minDistance = distances.min()!
            let expectedIndex = distances.firstIndex(of: minDistance)!
            let found = DashboardCarryOverStore.nearestAnchorIndex(anchorDays: anchorDays, salaryDay: salaryDay)
            XCTAssertEqual(found.index, expectedIndex, "salaire J\(salaryOffset)")
            XCTAssertEqual(found.distance, minDistance, "salaire J\(salaryOffset)")
        }
    }
}

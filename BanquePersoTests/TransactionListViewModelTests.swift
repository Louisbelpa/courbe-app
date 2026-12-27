import XCTest
import SwiftData
@testable import BanquePerso

@MainActor
final class TransactionListViewModelTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var vm: TransactionListViewModel!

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
        vm = TransactionListViewModel()
        vm.salaryDay = 1
    }

    override func tearDown() {
        vm = nil
        context = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Period computation

    func testSelectedPeriodStart_DefaultIsCurrentPeriod() {
        vm.selectedPeriodOffset = 0
        vm.salaryDay = 1
        let start = vm.selectedPeriodStart
        let cal = Calendar.current
        XCTAssertEqual(cal.component(.day, from: start), 1)
    }

    func testExplicitPeriod_OverridesOffset() {
        let explicitStart = Calendar.current.date(from: DateComponents(year: 2025, month: 6, day: 15))!
        let explicitEnd = Calendar.current.date(from: DateComponents(year: 2025, month: 7, day: 15))!
        vm.explicitPeriod = TransactionListViewModel.ExplicitPeriod(start: explicitStart, end: explicitEnd)
        vm.selectedPeriodOffset = 5

        XCTAssertEqual(vm.selectedPeriodStart, explicitStart)
        XCTAssertEqual(vm.selectedPeriodEnd, explicitEnd)
    }

    func testIsAtCurrentPeriod_TrueWhenNoOffsetAndNoExplicitPeriod() {
        vm.selectedPeriodOffset = 0
        vm.explicitPeriod = nil
        XCTAssertTrue(vm.isAtCurrentPeriod)
    }

    func testIsAtCurrentPeriod_FalseWithExplicitPeriod() {
        let start = Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 1))!
        let end = Calendar.current.date(from: DateComponents(year: 2025, month: 2, day: 1))!
        vm.explicitPeriod = TransactionListViewModel.ExplicitPeriod(start: start, end: end)
        XCTAssertFalse(vm.isAtCurrentPeriod)
    }

    // MARK: - updateTransactionListCache

    func testUpdateCache_SeparatesExpensesAndIncomes() {
        let cat = BanquePerso.Category(name: "Courses", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        context.insert(cat)

        let expense1 = Transaction(amount: 50, date: Date(), type: .expense, category: cat)
        let expense2 = Transaction(amount: 30, date: Date(), type: .expense, category: cat)
        let income = Transaction(amount: 2000, date: Date(), type: .income, incomeSource: .salary)
        context.insert(expense1)
        context.insert(expense2)
        context.insert(income)
        try? context.save()

        vm.periodTransactions = [expense1, expense2, income]
        vm.updateTransactionListCache(categories: [cat])

        XCTAssertEqual(vm.cachedPeriodExpenses.count, 2)
        XCTAssertEqual(vm.cachedPeriodIncomes.count, 1)
        XCTAssertEqual(vm.totalExpenses, 80, accuracy: 0.01)
        XCTAssertEqual(vm.totalIncomes, 2000, accuracy: 0.01)
    }

    func testUpdateCache_HiddenExpensesExcludedFromTotal() {
        let cat = BanquePerso.Category(name: "Test", icon: "star", colorHex: "#FF0000", sortOrder: 0)
        context.insert(cat)

        let visible = Transaction(amount: 50, date: Date(), type: .expense, category: cat)
        let hidden = Transaction(amount: 100, date: Date(), type: .expense, category: cat, isHidden: true)
        context.insert(visible)
        context.insert(hidden)
        try? context.save()

        vm.periodTransactions = [visible, hidden]
        vm.updateTransactionListCache(categories: [cat])

        XCTAssertEqual(vm.totalExpenses, 50, accuracy: 0.01)
    }

    func testUpdateCache_GroupsByCategory() {
        let food = BanquePerso.Category(name: "Alimentation", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        let transport = BanquePerso.Category(name: "Transport", icon: "car", colorHex: "#0000FF", sortOrder: 1)
        context.insert(food)
        context.insert(transport)

        let tx1 = Transaction(amount: 50, date: Date(), type: .expense, category: food)
        let tx2 = Transaction(amount: 30, date: Date(), type: .expense, category: food)
        let tx3 = Transaction(amount: 20, date: Date(), type: .expense, category: transport)
        context.insert(tx1)
        context.insert(tx2)
        context.insert(tx3)
        try? context.save()

        vm.periodTransactions = [tx1, tx2, tx3]
        vm.updateTransactionListCache(categories: [food, transport])

        XCTAssertEqual(vm.expensesByCategory.count, 2)
        let foodEntry = vm.expensesByCategory.first { $0.category.name == "Alimentation" }
        XCTAssertNotNil(foodEntry)
        XCTAssertEqual(foodEntry?.amount ?? 0, 80, accuracy: 0.01)
        XCTAssertEqual(foodEntry?.transactionCount, 2)
    }

    func testUpdateCache_SearchFilters() {
        let cat = BanquePerso.Category(name: "Test", icon: "star", colorHex: "#FF0000", sortOrder: 0)
        context.insert(cat)

        let tx1 = Transaction(amount: 50, date: Date(), type: .expense, merchant: "Carrefour", category: cat)
        let tx2 = Transaction(amount: 30, date: Date(), type: .expense, merchant: "Lidl", category: cat)
        context.insert(tx1)
        context.insert(tx2)
        try? context.save()

        vm.periodTransactions = [tx1, tx2]
        vm.searchText = "carrefour"
        vm.updateTransactionListCache(categories: [cat])

        XCTAssertEqual(vm.cachedPeriodExpenses.count, 1)
        XCTAssertEqual(vm.totalExpenses, 50, accuracy: 0.01)
    }

    func testUpdateCache_SplitExpensesGroupedBySplitCategories() {
        let food = BanquePerso.Category(name: "Alimentation", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        let home = BanquePerso.Category(name: "Maison", icon: "house", colorHex: "#00FF00", sortOrder: 1)
        context.insert(food)
        context.insert(home)

        let tx = Transaction(amount: 100, date: Date(), type: .expense, merchant: "Carrefour")
        tx.splitItems = [
            TransactionSplit(amount: 70, category: food, transaction: tx),
            TransactionSplit(amount: 30, category: home, transaction: tx)
        ]
        context.insert(tx)
        try? context.save()

        vm.periodTransactions = [tx]
        vm.updateTransactionListCache(categories: [food, home])

        XCTAssertEqual(vm.totalExpenses, 100, accuracy: 0.01)
        XCTAssertEqual(vm.expensesByCategory.count, 2)
        let foodEntry = vm.expensesByCategory.first { $0.category.id == food.id }
        let homeEntry = vm.expensesByCategory.first { $0.category.id == home.id }
        XCTAssertEqual(foodEntry?.amount ?? 0, 70, accuracy: 0.01)
        XCTAssertEqual(homeEntry?.amount ?? 0, 30, accuracy: 0.01)
        XCTAssertEqual(foodEntry?.transactionCount, 1)
        XCTAssertEqual(homeEntry?.transactionCount, 1)
    }

    // MARK: - isEmptyState

    func testIsEmptyState_ExpensesTab() {
        vm.cachedTotalExpenses = 0
        vm.cachedPeriodExpenses = []
        XCTAssertTrue(vm.isEmptyState(for: .expenses))
    }

    func testIsEmptyState_WithData() {
        vm.cachedTotalExpenses = 100
        XCTAssertFalse(vm.isEmptyState(for: .expenses))
    }

    // MARK: - resetAllCaches

    func testResetAllCaches_ClearsEverything() {
        vm.cachedTotalExpenses = 999
        vm.cachedTotalIncomes = 999
        vm.periodTransactions = [Transaction(amount: 50, type: .expense)]

        vm.resetAllCaches()

        XCTAssertEqual(vm.cachedTotalExpenses, 0)
        XCTAssertEqual(vm.cachedTotalIncomes, 0)
        XCTAssertTrue(vm.periodTransactions.isEmpty)
    }

    // MARK: - Rechargement évité si rien n'a changé

    private func refresh(force: Bool = false) {
        vm.refreshCaches(
            transactionContext: context, salaryDetectionContext: context, categories: [],
            defaultsProfileId: profileId, force: force
        )
    }

    private let profileId = UUID()

    func testRefreshCaches_SkipsWhenNothingChangedAndReloadsAfterSave() throws {
        let tx = Transaction(amount: 50, date: Date(), type: .expense)
        context.insert(tx)
        context.safeSave()
        refresh()
        XCTAssertEqual(vm.cachedTotalExpenses, 50)

        vm.cachedTotalExpenses = -1
        refresh()
        XCTAssertEqual(vm.cachedTotalExpenses, -1, "Rien n'a changé : pas de rechargement")
        refresh(force: true)
        XCTAssertEqual(vm.cachedTotalExpenses, 50)

        tx.amount = 70
        refresh()
        XCTAssertEqual(vm.cachedTotalExpenses, 70, "Modification pas encore enregistrée")

        tx.amount = 80
        try context.save()
        refresh()
        XCTAssertEqual(vm.cachedTotalExpenses, 80, "Enregistrement hors safeSave")

        context.delete(tx)
        context.safeSave()
        XCTAssertTrue(vm.holdsDeletedTransactions)
        refresh()
        XCTAssertEqual(vm.cachedTotalExpenses, 0)
        XCTAssertFalse(vm.holdsDeletedTransactions)
    }

    func testMonthPeriodStartDates_FollowsChanges() throws {
        func dates() -> [Date] {
            SalaryDetection.monthPeriodStartDates(from: context, salaryDay: 1, defaultsProfileId: profileId)
        }
        let day = Calendar.current.startOfDay(for: Date().addingTimeInterval(-40 * 86_400))
        let salary = Transaction(amount: 2000, date: day, note: "VIR ENTREPRISE", type: .income, incomeSource: .salary)
        context.insert(salary)
        context.safeSave()
        XCTAssertEqual(dates(), [day])
        XCTAssertEqual(dates(), [day])

        // Même nombre d'opérations, date différente : le résultat gardé ne doit pas resservir.
        let moved = Calendar.current.startOfDay(for: day.addingTimeInterval(3 * 86_400 + 7_200))
        salary.date = moved
        try context.save()
        XCTAssertEqual(dates(), [moved])

        // Enregistrement par un autre contexte de la même base (import en arrière-plan).
        let background = ModelContext(container)
        let second = Calendar.current.startOfDay(for: Date().addingTimeInterval(-10 * 86_400))
        background.insert(Transaction(amount: 2000, date: second, note: "VIR ENTREPRISE", type: .income, incomeSource: .salary))
        try background.save()
        XCTAssertEqual(dates(), [second, moved])
    }

    func testRemoveGlobalDuplicates_ChecksAgainAfterNewDuplicate() {
        let day = Date()
        func insertCopy() {
            context.insert(Transaction(amount: 12, date: day, note: "CAFE", type: .expense, merchant: "CAFE"))
            context.safeSave()
        }
        func count() -> Int { (try? context.fetchCount(FetchDescriptor<Transaction>())) ?? -1 }

        insertCopy()
        EnableBankingService.removeGlobalDuplicateTransactions(modelContext: context)
        EnableBankingService.removeGlobalDuplicateTransactions(modelContext: context)
        XCTAssertEqual(count(), 1)

        insertCopy()
        EnableBankingService.removeGlobalDuplicateTransactions(modelContext: context)
        context.safeSave()
        XCTAssertEqual(count(), 1)
    }
}

import XCTest
import SwiftData
@testable import BanquePerso

final class BudgetTrackerTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    @MainActor
    override func setUp() {
        super.setUp()
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try! ModelContainer(
            for: Transaction.self, TransactionSplit.self, BanquePerso.Category.self, Account.self,
                FinaryAccount.self, AutoCategorizationRule.self,
                PortfolioSnapshot.self, EpargneSnapshot.self,
                ManualInvestmentAccount.self, ManualInvestmentPosition.self,
            configurations: config
        )
        context = container.mainContext
    }

    @MainActor
    func testNoBudgetReturnsEmpty() {
        let cat = BanquePerso.Category(name: "Test", icon: "star", colorHex: "#FF0000", sortOrder: 0, budgetAmount: nil)
        context.insert(cat)
        try? context.save()

        let now = Date()
        let start = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: start, periodEnd: now)
        XCTAssertTrue(statuses.isEmpty)
    }

    @MainActor
    func testBudgetWithinLimit() {
        let cat = BanquePerso.Category(name: "Alimentation", icon: "cart", colorHex: "#FF0000", sortOrder: 0, budgetAmount: 300)
        context.insert(cat)

        let tx = Transaction(amount: 100, date: Date(), type: .expense, merchant: "Carrefour")
        tx.category = cat
        context.insert(tx)
        try? context.save()

        let now = Date()
        let start = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: start, periodEnd: now)
        XCTAssertEqual(statuses.count, 1)
        XCTAssertFalse(statuses.first!.isOverBudget)
        XCTAssertEqual(statuses.first!.spentAmount, 100, accuracy: 0.01)
    }

    @MainActor
    func testBudgetOverLimit() {
        let cat = BanquePerso.Category(name: "Restaurants", icon: "fork.knife", colorHex: "#FF0000", sortOrder: 0, budgetAmount: 100)
        context.insert(cat)

        let tx = Transaction(amount: 150, date: Date(), type: .expense, merchant: "McDonald's")
        tx.category = cat
        context.insert(tx)
        try? context.save()

        let now = Date()
        let start = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: start, periodEnd: now)
        XCTAssertEqual(statuses.count, 1)
        XCTAssertTrue(statuses.first!.isOverBudget)
    }

    @MainActor
    func testAlertStatusesFiltersCorrectly() {
        // Catégorie sous 80% → pas d'alerte
        let cat1 = BanquePerso.Category(name: "Test1", icon: "star", colorHex: "#FF0000", sortOrder: 0, budgetAmount: 1000)
        context.insert(cat1)
        let tx1 = Transaction(amount: 100, date: Date(), type: .expense)
        tx1.category = cat1
        context.insert(tx1)

        // Catégorie à 90% → alerte
        let cat2 = BanquePerso.Category(name: "Test2", icon: "star", colorHex: "#00FF00", sortOrder: 1, budgetAmount: 100)
        context.insert(cat2)
        let tx2 = Transaction(amount: 90, date: Date(), type: .expense)
        tx2.category = cat2
        context.insert(tx2)
        try? context.save()

        let now = Date()
        let start = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let alerts = BudgetTracker.alertStatuses(context: context, periodStart: start, periodEnd: now)
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.category.name, "Test2")
    }

    @MainActor
    func testBudgetProgressCalculation() {
        let cat = BanquePerso.Category(name: "Shopping", icon: "bag", colorHex: "#FF0000", sortOrder: 0, budgetAmount: 200)
        context.insert(cat)

        let tx = Transaction(amount: 100, date: Date(), type: .expense)
        tx.category = cat
        context.insert(tx)
        try? context.save()

        let now = Date()
        let start = Calendar.current.date(byAdding: .month, value: -1, to: now)!
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: start, periodEnd: now)
        XCTAssertEqual(statuses.first!.progress, 0.5, accuracy: 0.01)
        XCTAssertEqual(statuses.first!.remaining, 100, accuracy: 0.01)
    }
}

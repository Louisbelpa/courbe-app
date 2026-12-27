import XCTest
import SwiftData
@testable import BanquePerso

/// Tests utilisant un jeu de données inventé (`scripts/generer_donnees_test.py`).
/// Objectif : détecter les régressions sur la logique métier avec un an d’opérations.
@MainActor
final class FixtureTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = try makeContainerFromFixture()
        context = container.mainContext
    }

    override func tearDown() {
        context = nil
        container = nil
    }

    // MARK: - Chargement de la fixture

    func testFixtureLoadsTransactions() throws {
        let count = try context.fetch(FetchDescriptor<Transaction>()).count
        XCTAssertGreaterThan(count, 0, "La fixture doit contenir des transactions")
    }

    func testFixtureLoadsAccounts() throws {
        let count = try context.fetch(FetchDescriptor<Account>()).count
        XCTAssertGreaterThan(count, 0, "La fixture doit contenir des comptes")
    }

    func testFixtureLoadsCategories() throws {
        let count = try context.fetch(FetchDescriptor<BanquePerso.Category>()).count
        XCTAssertGreaterThan(count, 0, "La fixture doit contenir des catégories")
    }

    // MARK: - Régression : déduplication à l'import

    func testDoubleImportNoDuplicates() throws {
        let countBefore = try context.fetch(FetchDescriptor<Transaction>()).count
        XCTAssertGreaterThan(countBefore, 0)

        // Recharger et importer une deuxième fois le même fichier
        let fixtureURL = URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/donnees_inventees.json")
        let data = try Data(contentsOf: fixtureURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let full = try decoder.decode(BackupService.FullAppBackup.self, from: data)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let v1Data = try encoder.encode(full.profileStores.first!.store)
        _ = BackupService.importJSON(data: v1Data, context: context)

        let countAfter = try context.fetch(FetchDescriptor<Transaction>()).count
        XCTAssertEqual(countBefore, countAfter, "Un double import ne doit créer aucun doublon")
    }

    // MARK: - Régression : DashboardViewModel

    func testFetchPeriodTransactionsReturnsResults() throws {
        let vm = DashboardViewModel()
        vm.salaryDay = 1
        let start = Calendar.current.date(byAdding: .year, value: -5, to: Date())!
        let results = vm.fetchPeriodTransactions(context: context, start: start, end: Date())
        XCTAssertGreaterThan(results.count, 0, "fetchPeriodTransactions doit retourner des transactions")
    }

    func testRefreshDerivedCachesDoesNotCrash() throws {
        let accounts = try context.fetch(FetchDescriptor<Account>())
        let categories = try context.fetch(FetchDescriptor<BanquePerso.Category>())
        let vm = DashboardViewModel()
        vm.salaryDay = 1
        vm.refreshDerivedCaches(accounts: accounts, categories: categories, context: context)
        // Invariant : le solde calculé est une valeur finie
        XCTAssertTrue(vm.derived.currentAccountBalance.isFinite)
    }

    func testComputeTotalsWithRealTransactions() throws {
        let vm = DashboardViewModel()
        vm.salaryDay = 1
        let start = Calendar.current.date(byAdding: .year, value: -5, to: Date())!
        let transactions = vm.fetchPeriodTransactions(context: context, start: start, end: Date())
        let totals = vm.computeTotals(
            periodTransactions: transactions,
            periodStart: start,
            periodEnd: Date()
        )
        // Invariant : les montants sont finis et les dépenses ≥ 0
        XCTAssertTrue(totals.totalExpenses.isFinite)
        XCTAssertTrue(totals.totalIncome.isFinite)
        XCTAssertGreaterThanOrEqual(totals.totalExpenses, 0)
        XCTAssertGreaterThanOrEqual(totals.totalIncome, 0)
    }
}

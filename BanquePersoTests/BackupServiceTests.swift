import XCTest
import SwiftData
@testable import BanquePerso

final class BackupServiceTests: XCTestCase {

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
                SavingsGoal.self,
            configurations: config
        )
        context = container.mainContext
    }

    private func makeComprehensiveBackupData() -> BackupService.BackupData {
        let now = Date()
        let categoryId = UUID()
        let accountId = UUID()
        let transactionId = UUID()
        let ruleId = UUID()
        let manualAccountId = UUID()
        let manualPositionId = UUID()
        let savingsGoalId = UUID()

        return BackupService.BackupData(
            version: 2,
            exportDate: now,
            transactions: [
                .init(
                    id: transactionId.uuidString,
                    amount: 42.0,
                    date: now,
                    note: "Tx import",
                    type: TransactionType.expense.rawValue,
                    incomeSource: nil,
                    merchant: "Merchant import",
                    isRecurrent: false,
                    recurrenceFrequencyRaw: nil,
                    recurrenceDivisor: nil,
                    isHidden: false,
                    categoryId: categoryId.uuidString,
                    accountId: accountId.uuidString,
                    finaryTransactionId: "finary-tx-1",
                    ebBookingDateRaw: nil,
                    ebValueDateRaw: nil,
                    ebTransactionDateRaw: nil,
                    ebEntryReferenceRaw: nil,
                    ebTransactionIdRaw: "eb-tx-1",
                    ebReferenceNumber: nil,
                    ebApiNote: nil,
                    ebResponseKeysSample: nil,
                    splitItems: nil,
                    financeKitTransactionId: nil,
                    creditedToManualAccountId: nil,
                    debitedFromManualAccountId: nil,
                    bankTransactionStatus: "BOOK",
                    creditorIban: nil
                )
            ],
            accounts: [
                .init(
                    id: accountId.uuidString,
                    name: "Compte import",
                    balance: 123.0,
                    isSavings: false,
                    sortOrder: 0,
                    iconName: "building.columns.fill",
                    finaryAccountId: "bank-linked-1",
                    showInEpargneSection: false,
                    colorHex: nil,
                    isHidden: false,
                    manualBalanceAsOfDate: nil
                )
            ],
            categories: [
                .init(
                    id: categoryId.uuidString,
                    name: "Cat import",
                    icon: "tag",
                    colorHex: "#123456",
                    isDefault: false,
                    sortOrder: 0,
                    budgetAmount: nil
                )
            ],
            autoRules: [
                .init(
                    id: ruleId.uuidString,
                    keyword: "merchant",
                    categoryId: categoryId.uuidString,
                    isActive: true,
                    sortOrder: 0
                )
            ],
            finaryAccounts: [
                .init(
                    id: "fa-1",
                    name: "Finary A",
                    balance: 1000,
                    bankName: "Bank",
                    accountType: "checking",
                    currencyCode: "EUR",
                    lastSyncedAt: now,
                    isHidden: false,
                    upnl: nil,
                    buyingValue: nil
                )
            ],
            portfolioSnapshots: [
                .init(date: now, finaryTotal: 900, powensTotal: 0)
            ],
            manualInvestmentAccounts: [
                .init(
                    id: manualAccountId.uuidString,
                    name: "PEA manuel",
                    isHidden: false,
                    createdAt: now,
                    updatedAt: now,
                    positions: [
                        .init(
                            id: manualPositionId.uuidString,
                            symbol: "ACME",
                            name: "Acme",
                            quantity: 2,
                            purchasePrice: 50,
                            purchaseDate: now,
                            currencyCode: "EUR",
                            lastPrice: 52,
                            lastPriceUpdatedAt: now
                        )
                    ]
                )
            ],
            savingsGoals: [
                .init(
                    id: savingsGoalId.uuidString,
                    name: "Coussin",
                    targetAmount: 1000,
                    currentAmount: 200,
                    icon: "target",
                    colorHex: "#2D6A4F",
                    deadline: nil,
                    createdAt: now,
                    isCompleted: false
                )
            ],
            epargneSnapshots: [
                .init(date: now, total: 700)
            ]
        )
    }

    @MainActor
    func testExportEmptyDatabase() {
        let result = BackupService.exportJSON(context: context)
        switch result {
        case .success(let data):
            XCTAssertGreaterThan(data.count, 0)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            XCTAssertNotNil(json)
            XCTAssertNotNil(json?["version"])
            XCTAssertNotNil(json?["exportDate"])
        case .failure(let error):
            XCTFail("Export échoué : \(error)")
        }
    }

    @MainActor
    func testExportAndImportRoundTrip() {
        // Créer des données
        let cat = BanquePerso.Category(name: "Test Cat", icon: "star", colorHex: "#FF0000", sortOrder: 0, budgetAmount: 200)
        context.insert(cat)
        let account = Account(name: "Compte Test", balance: 1000, sortOrder: 0)
        context.insert(account)
        let tx = Transaction(amount: 42.50, date: Date(), type: .expense, merchant: "Test Merchant")
        tx.category = cat
        tx.account = account
        context.insert(tx)
        try? context.save()

        // Exporter
        let exportResult = BackupService.exportJSON(context: context)
        guard case .success(let data) = exportResult else {
            XCTFail("Export échoué")
            return
        }

        // Supprimer
        context.delete(tx)
        context.delete(account)
        context.delete(cat)
        try? context.save()

        // Importer
        let importResult = BackupService.importJSON(data: data, context: context)
        switch importResult {
        case .success(let result):
            XCTAssertEqual(result.categoriesImported, 1)
            XCTAssertEqual(result.accountsImported, 1)
            XCTAssertEqual(result.transactionsImported, 1)

            // Vérifier que les relations (category/account) ont bien été restaurées.
            let importedTxs = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
            XCTAssertEqual(importedTxs.count, 1)

            let importedTx = importedTxs.first
            XCTAssertEqual(importedTx?.merchant, "Test Merchant")
            XCTAssertEqual(importedTx?.type, .expense)
            XCTAssertEqual(importedTx?.category?.name, "Test Cat")
            XCTAssertEqual(importedTx?.account?.name, "Compte Test")
        case .failure(let error):
            XCTFail("Import échoué : \(error)")
        }
    }

    @MainActor
    func testImportInvalidJSON() {
        let invalidData = "not json".data(using: .utf8)!
        let result = BackupService.importJSON(data: invalidData, context: context)
        switch result {
        case .success:
            XCTFail("Devrait échouer avec du JSON invalide")
        case .failure:
            break // Attendu
        }
    }

    @MainActor
    func testImportUnsupportedVersion() {
        let payload: [String: Any] = [
            "version": 999,
            "exportDate": "2020-01-01T00:00:00Z",
            "transactions": [],
            "accounts": [],
            "categories": [],
            "autoRules": [],
            "finaryAccounts": [],
            "portfolioSnapshots": [],
            "manualInvestmentAccounts": [],
            "savingsGoals": []
        ]

        let data = try! JSONSerialization.data(withJSONObject: payload, options: [])
        let result = BackupService.importJSON(data: data, context: context)

        switch result {
        case .success:
            XCTFail("Devrait échouer pour une version non supportée.")
        case .failure(let error):
            XCTAssertTrue(
                error.localizedDescription.lowercased().contains("non support"),
                "Message inattendu : \(error.localizedDescription)"
            )
        }
    }

    @MainActor
    func testRecurrenceDetectorDetectsMonthlyExpense() {
        let cal = Calendar.current
        let now = Date()
        let d1 = cal.startOfDay(for: cal.date(byAdding: .day, value: -90, to: now)!)
        let d2 = cal.startOfDay(for: cal.date(byAdding: .day, value: -60, to: now)!)
        let d3 = cal.startOfDay(for: cal.date(byAdding: .day, value: -30, to: now)!)

        // 3 dépenses identiques espacées ~30 jours -> fréquence mensuelle.
        let t1 = Transaction(amount: 15.0, date: d1, type: .expense, merchant: "NETFLIX")
        let t2 = Transaction(amount: 15.0, date: d2, type: .expense, merchant: "NETFLIX")
        let t3 = Transaction(amount: 15.0, date: d3, type: .expense, merchant: "NETFLIX")

        context.insert(t1)
        context.insert(t2)
        context.insert(t3)
        try? context.save()

        let suggestions = RecurrenceDetector.detectRecurrences(context: context)
        XCTAssertEqual(suggestions.count, 1)

        let suggestion = suggestions.first!
        XCTAssertEqual(suggestion.merchant, "NETFLIX")
        XCTAssertEqual(suggestion.occurrences, 3)
        XCTAssertEqual(suggestion.frequency, .monthly)

        RecurrenceDetector.applySuggestion(suggestion, context: context)
        try? context.save()

        let updatedTxs = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        XCTAssertEqual(updatedTxs.count, 3)
        for tx in updatedTxs {
            XCTAssertTrue(tx.isRecurrent)
            XCTAssertEqual(tx.recurrenceFrequency, .monthly)
        }
    }

    @MainActor
    func testExportContainsAllFields() {
        let cat = BanquePerso.Category(name: "Alimentation", icon: "cart", colorHex: "#E07A5F", sortOrder: 0, budgetAmount: 300)
        context.insert(cat)
        try? context.save()

        guard case .success(let data) = BackupService.exportJSON(context: context),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("Export échoué")
            return
        }

        XCTAssertNotNil(json["categories"])
        XCTAssertNotNil(json["transactions"])
        XCTAssertNotNil(json["accounts"])
        XCTAssertNotNil(json["version"])
    }

    @MainActor
    func testExportImportPreservesSplitItems() {
        let catFood = BanquePerso.Category(name: "Courses", icon: "cart", colorHex: "#FF0000", sortOrder: 0)
        let catHome = BanquePerso.Category(name: "Maison", icon: "house", colorHex: "#00FF00", sortOrder: 1)
        context.insert(catFood)
        context.insert(catHome)

        let tx = Transaction(amount: 100, date: Date(), note: "Panier", type: .expense, merchant: "Carrefour", category: nil)
        tx.splitItems = [
            TransactionSplit(amount: 60, category: catFood, transaction: tx),
            TransactionSplit(amount: 40, category: catHome, transaction: tx)
        ]
        context.insert(tx)
        try? context.save()

        guard case .success(let data) = BackupService.exportJSON(context: context) else {
            XCTFail("Export échoué")
            return
        }

        let allTx = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        let allCats = (try? context.fetch(FetchDescriptor<BanquePerso.Category>())) ?? []
        for t in allTx { context.delete(t) }
        for c in allCats { context.delete(c) }
        try? context.save()

        guard case .success = BackupService.importJSON(data: data, context: context) else {
            XCTFail("Import échoué")
            return
        }

        let importedTxs = (try? context.fetch(FetchDescriptor<Transaction>())) ?? []
        XCTAssertEqual(importedTxs.count, 1)
        let imported = importedTxs[0]
        XCTAssertEqual(imported.splitItems.count, 2)
        XCTAssertNil(imported.category)
        let total = imported.splitItems.reduce(0) { $0 + $1.amount }
        XCTAssertEqual(total, 100, accuracy: 0.01)
    }

    @MainActor
    func testImportBackupDataIsIdempotentOnReimport() {
        let backup = makeComprehensiveBackupData()

        let first = BackupService.importBackupData(backup: backup, into: context)
        guard case .success(let firstResult) = first else {
            XCTFail("Le premier import doit réussir")
            return
        }

        XCTAssertEqual(firstResult.categoriesImported, 1)
        XCTAssertEqual(firstResult.accountsImported, 1)
        XCTAssertEqual(firstResult.transactionsImported, 1)
        XCTAssertEqual(firstResult.rulesImported, 1)
        XCTAssertEqual(firstResult.finaryAccountsImported, 1)
        XCTAssertEqual(firstResult.snapshotsImported, 1)
        XCTAssertEqual(firstResult.epargneSnapshotsImported, 1)
        XCTAssertEqual(firstResult.manualAccountsImported, 1)
        XCTAssertEqual(firstResult.savingsGoalsImported, 1)

        let second = BackupService.importBackupData(backup: backup, into: context)
        guard case .success(let secondResult) = second else {
            XCTFail("Le second import doit réussir")
            return
        }

        XCTAssertEqual(secondResult.categoriesImported, 0)
        XCTAssertEqual(secondResult.accountsImported, 0)
        XCTAssertEqual(secondResult.transactionsImported, 0)
        XCTAssertEqual(secondResult.rulesImported, 0)
        XCTAssertEqual(secondResult.finaryAccountsImported, 0)
        XCTAssertEqual(secondResult.snapshotsImported, 0)
        XCTAssertEqual(secondResult.epargneSnapshotsImported, 0)
        XCTAssertEqual(secondResult.manualAccountsImported, 0)
        XCTAssertEqual(secondResult.savingsGoalsImported, 0)

        XCTAssertEqual((try? context.fetch(FetchDescriptor<BanquePerso.Category>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<Account>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<Transaction>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<AutoCategorizationRule>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<FinaryAccount>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<PortfolioSnapshot>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<EpargneSnapshot>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<ManualInvestmentAccount>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<ManualInvestmentPosition>()))?.count, 1)
        XCTAssertEqual((try? context.fetch(FetchDescriptor<SavingsGoal>()))?.count, 1)
    }
}

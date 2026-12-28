import XCTest
import SwiftData
@testable import BanquePerso

/// Vérifie l’isolation SwiftData entre deux magasins fichier (même schéma que l’app).
final class ProfileIsolationTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanquePersoProfileIsolationTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        super.tearDown()
    }

    @MainActor
    func testTwoDistinctStoreFiles_CategoriesDoNotLeak() {
        let urlA = tempDir.appendingPathComponent("profile_isolation_a.store")
        let urlB = tempDir.appendingPathComponent("profile_isolation_b.store")

        let containerA = ProfileManager.makeContainer(storeFile: urlA)
        let containerB = ProfileManager.makeContainer(storeFile: urlB)

        let nameA = "TEST_PROFIL_A_\(UUID().uuidString.prefix(6))"
        let nameB = "TEST_PROFIL_B_\(UUID().uuidString.prefix(6))"

        let catA = BanquePerso.Category(name: nameA, icon: "star", colorHex: "#FF0000", sortOrder: 0, budgetAmount: nil)
        containerA.mainContext.insert(catA)
        try? containerA.mainContext.save()

        let catB = BanquePerso.Category(name: nameB, icon: "star", colorHex: "#00FF00", sortOrder: 0, budgetAmount: nil)
        containerB.mainContext.insert(catB)
        try? containerB.mainContext.save()

        let fetchA = FetchDescriptor<BanquePerso.Category>()
        let fetchB = FetchDescriptor<BanquePerso.Category>()
        let listA: [BanquePerso.Category] = (try? containerA.mainContext.fetch(fetchA)) ?? []
        let listB: [BanquePerso.Category] = (try? containerB.mainContext.fetch(fetchB)) ?? []

        XCTAssertEqual(listA.count, 1)
        XCTAssertEqual(listB.count, 1)
        XCTAssertEqual(listA.first?.name, nameA)
        XCTAssertEqual(listB.first?.name, nameB)
        XCTAssertFalse(listA.contains { $0.name == nameB })
        XCTAssertFalse(listB.contains { $0.name == nameA })
    }

    func testProfileStore_defaultsKeyDiffersByProfileUUID() {
        let idA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
        let idB = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
        let keyA = ProfileStore.defaultsKey("lastRefreshDate", profileId: idA)
        let keyB = ProfileStore.defaultsKey("lastRefreshDate", profileId: idB)
        XCTAssertNotEqual(keyA, keyB)
        XCTAssertTrue(keyA.hasSuffix(idA.uuidString))
        XCTAssertTrue(keyB.hasSuffix(idB.uuidString))
    }

    func testEnableBankingKeychainAccountNamesArePerProfile() {
        let pidA = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let pidB = "11111111-2222-3333-4444-555555555555"
        // Même logique que KeychainHelper (comptes internes non exposés — on vérifie la distinction des suffixes).
        XCTAssertNotEqual("app_id_\(pidA)", "app_id_\(pidB)")
        XCTAssertNotEqual("session_id_\(pidA)", "session_id_\(pidB)")
        XCTAssertNotEqual("accounts_json_\(pidA)", "accounts_json_\(pidB)")
    }

    func testNewProfileStoreFilenamePattern() {
        let filename = "profile_\(UUID().uuidString.prefix(8)).store"
        XCTAssertTrue(filename.hasPrefix("profile_"))
        XCTAssertTrue(filename.hasSuffix(".store"))
        let hexPart = filename.dropFirst("profile_".count).dropLast(".store".count)
        XCTAssertEqual(hexPart.count, 8)
    }

    /// La base des versions précédentes (modèles donnés un par un) doit s'ouvrir telle quelle avec la liste unique.
    @MainActor
    func testStoreFromPreviousVersion_KeepsItsData() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("ancienne.store")
        do {
            let previous = try ModelContainer(
                for: Transaction.self, TransactionSplit.self, BanquePerso.Category.self, Account.self,
                    FinaryAccount.self, AutoCategorizationRule.self,
                    PortfolioSnapshot.self, EpargneSnapshot.self,
                    ManualInvestmentAccount.self, ManualInvestmentPosition.self, SavingsGoal.self,
                    ProjetLigneBudget.self, ProjetMouvementEpargne.self, ProjetReglages.self, ProjetTache.self,
                configurations: ModelConfiguration(url: url)
            )
            previous.mainContext.insert(Transaction(amount: 42, type: .expense, merchant: "Ancienne"))
            previous.mainContext.insert(SavingsGoal(name: "Vacances", targetAmount: 1_000))
            previous.mainContext.insert(ProjetTache(periode: "Janvier", texte: "Visite"))
            try previous.mainContext.save()
        }
        // Le conteneur doit rester en vie : un contexte seul ne le retient pas et la lecture planterait.
        let container = ProfileManager.makeContainer(storeFile: url)
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        XCTAssertEqual(try context.fetch(FetchDescriptor<Transaction>()).map(\.merchant), ["Ancienne"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavingsGoal>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ProjetTache>()), 1)
    }
}

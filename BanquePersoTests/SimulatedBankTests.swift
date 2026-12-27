import XCTest
import SwiftData
@testable import BanquePerso

/// Le vrai code de synchro, de solde et de pastille, nourri par la banque simulée.
@MainActor
final class SimulatedBankTests: XCTestCase {

    private var container: ModelContainer!
    private var profileId: UUID!
    private let runner = SimulatedBankRunner.shared

    override func setUp() async throws {
        SimulatedBank.isEnabledForTests = true
        container = try makeEmptyContainer()
        profileId = UUID()
        let isReady = await runner.setUp(profileId: profileId, context: container.mainContext)
        XCTAssertTrue(isReady, "Connexion à la banque simulée impossible (Keychain ?)")
    }

    override func tearDown() async throws {
        // Laisse finir le nettoyage différé de l'import avant de libérer la base.
        try await Task.sleep(for: .milliseconds(500))
        DashboardViewModel.releaseRetainedViewModel(forProfileId: profileId)
        ProfilePreferencesStore.releaseStore(for: profileId)
        let pid = profileId.uuidString
        _ = KeychainHelper.deleteEBSessionId(profileId: pid)
        _ = KeychainHelper.deleteEBAccounts(profileId: pid)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasSuffix("_\(pid)") {
            UserDefaults.standard.removeObject(forKey: key)
        }
        SimulatedBank.isEnabledForTests = false
        container = nil
    }

    private func check(_ scenario: SimulatedBankRunner.Scenario, line: UInt = #line) async throws {
        let result = await runner.run(scenario, profileId: profileId, context: container.mainContext)
        let outcome = try XCTUnwrap(result, line: line)
        XCTAssertEqual(outcome.balance.shown, outcome.balance.expected, accuracy: 0.005, "solde, \(scenario)", line: line)
        XCTAssertEqual(outcome.afterCharges.shown, outcome.afterCharges.expected, accuracy: 0.005, "après charges, \(scenario)", line: line)
        if let expected = outcome.newBadges.expected {
            XCTAssertEqual(outcome.newBadges.shown, expected, "pastille, \(scenario)", line: line)
        }
    }

    func testChargeDebitedBetweenTwoSyncs() async throws {
        try await check(.chargeDebited)
        try await check(.chargeDebited)
    }

    func testPendingPurchaseThenBooked_BadgeLightsOnce() async throws {
        try await check(.pendingPurchase)
        try await check(.purchaseBooked)
    }

    func testChargeImportedInBackground() async throws {
        try await check(.backgroundCharge)
    }

    func testPriceIncreaseCountsAsPaid() async throws {
        try await check(.priceIncrease)
        try await check(.chargeDebited)
    }

    func testBankFailuresKeepAmounts() async throws {
        try await check(.silentAccount)
        try await check(.bankDown)
        try await check(.chargeDebited)
    }

    func testBigSyncKeepsAmounts() async throws {
        try await check(.bigSync)
        try await check(.pendingPurchase)
    }

    /// Même enchaînement que le bouton « Tout tester ».
    func testAllScenariosInARow() async throws {
        for scenario in SimulatedBankRunner.Scenario.allCases { try await check(scenario) }
    }

    func testUnavailableOutsidePreprod() {
        SimulatedBank.isEnabledForTests = false
        defer { SimulatedBank.isEnabledForTests = true }
        XCTAssertNil(SimulatedBank.load(profileId: profileId))
        XCTAssertFalse(SimulatedBank.handles(URL(string: "https://api.enablebanking.com/accounts/simbank-main-x/balances")!))
    }
}

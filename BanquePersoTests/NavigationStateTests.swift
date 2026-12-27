import XCTest
@testable import BanquePerso

@MainActor
final class NavigationStateTests: XCTestCase {

    private var nav: NavigationState!

    override func setUp() {
        super.setUp()
        nav = NavigationState()
    }

    override func tearDown() {
        nav = nil
        super.tearDown()
    }

    // MARK: - Initial state

    func testInitialState_IsHomeTab() {
        XCTAssertEqual(nav.selectedTab, 0)
        XCTAssertNil(nav.pendingAnalyseSubTab)
        XCTAssertFalse(nav.showEpargneCategorySheet)
        XCTAssertNil(nav.epargnePeriod)
    }

    // MARK: - navigateToHome

    func testNavigateToHome_SetsTabToZero() {
        nav.selectedTab = 2
        nav.navigateToHome()
        XCTAssertEqual(nav.selectedTab, 0)
    }

    // MARK: - navigateToAnalyse

    func testNavigateToAnalyse_SetsTabTo1() {
        nav.navigateToAnalyse()
        XCTAssertEqual(nav.selectedTab, 1)
    }

    func testNavigateToAnalyse_WithSubTab_SetsPending() {
        nav.navigateToAnalyse(subTab: .revenus)
        XCTAssertEqual(nav.selectedTab, 1)
        XCTAssertEqual(nav.pendingAnalyseSubTab, .revenus)
    }

    func testNavigateToAnalyse_WithExpenses_SetsPending() {
        nav.navigateToAnalyse(subTab: .expenses)
        XCTAssertEqual(nav.pendingAnalyseSubTab, .expenses)
    }

    func testNavigateToAnalyse_WithoutSubTab_DoesNotOverridePending() {
        nav.pendingAnalyseSubTab = .revenus
        nav.navigateToAnalyse()
        XCTAssertEqual(nav.selectedTab, 1)
        XCTAssertEqual(nav.pendingAnalyseSubTab, .revenus)
    }

    // MARK: - openEpargneCategory

    func testOpenEpargneCategory_SetsSheetAndPeriod() {
        let start = Date()
        let end = Calendar.current.date(byAdding: .month, value: 1, to: start)!

        nav.openEpargneCategory(periodStart: start, periodEnd: end)

        XCTAssertTrue(nav.showEpargneCategorySheet)
        XCTAssertNotNil(nav.epargnePeriod)
        XCTAssertEqual(nav.epargnePeriod?.start, start)
        XCTAssertEqual(nav.epargnePeriod?.end, end)
    }
}

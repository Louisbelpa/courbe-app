import XCTest
@testable import BanquePerso

final class CurveDataTests: XCTestCase {
    private let cal = Calendar.current

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    // MARK: - Tracé

    func testCurvePassesThroughValuesWithoutOvershoot() {
        let values: [Double] = [10, 80, 80, 20, 25, 0]
        let samples = CurveSampler.samples(values)
        XCTAssertEqual(samples.count, CurveSampler.count + 1)
        XCTAssertEqual(samples.first ?? 0, 10, accuracy: 0.001)
        XCTAssertEqual(samples.last ?? -1, 0, accuracy: 0.001)
        XCTAssertLessThanOrEqual(samples.max() ?? 0, 80.001)
        XCTAssertGreaterThanOrEqual(samples.min() ?? -1, -0.001)
    }

    func testCurveHandlesShortSeries() {
        XCTAssertEqual(Set(CurveSampler.samples([])), [0])
        XCTAssertEqual(Set(CurveSampler.samples([5])), [5])
        XCTAssertEqual(CurveSampler.samples([0, 10], softened: true).last, 10)
    }

    // MARK: - Solde d'un compte

    func testAccountHistoryWalksBackFromBankBalance() {
        let points = AccountHistory.points(
            balance: 1_000,
            movements: [
                .init(date: date(2026, 12, 12), amount: 500),
                .init(date: date(2026, 12, 14), amount: -80),
                .init(date: date(2026, 12, 20), amount: -300)
            ],
            from: nil,
            now: date(2026, 12, 15)
        )
        // Du premier mouvement à aujourd'hui ; celui du 20 n'est pas encore passé.
        XCTAssertEqual(points.map(\.value), [1_080, 1_080, 1_000, 1_000])
        XCTAssertEqual(points.first?.date, cal.startOfDay(for: date(2026, 12, 12)))
        XCTAssertEqual(points.last?.date, cal.startOfDay(for: date(2026, 12, 15)))
    }

    func testAccountHistoryIsThinnedOutButKeepsToday() {
        let points = AccountHistory.points(
            balance: 50, movements: [.init(date: date(2024, 1, 5), amount: 50)], from: nil, now: date(2026, 12, 15)
        )
        XCTAssertLessThanOrEqual(points.count, 180)
        XCTAssertEqual(points.last?.value, 50)
        XCTAssertEqual(points.last?.date, cal.startOfDay(for: date(2026, 12, 15)))
    }

    func testAccountHistoryWithoutMovementIsFlat() {
        XCTAssertEqual(AccountHistory.points(balance: 20, movements: [], from: nil, now: date(2026, 12, 15)).map(\.value), [20, 20])
    }

    // MARK: - Solde jour par jour

    private func timeline(afterCharges: Double = 400, expected: [BalanceTimeline.Expected]? = nil, nextSalary: Date? = nil) -> BalanceTimeline {
        BalanceTimeline(
            start: date(2026, 12, 1),
            nextSalary: nextSalary ?? date(2026, 12, 31),
            now: date(2026, 12, 15),
            balance: 1_000,
            afterCharges: afterCharges,
            past: [
                .init(id: UUID(), date: date(2026, 12, 1), title: "Salaire", detail: "", amount: 2_000),
                .init(id: UUID(), date: date(2026, 12, 10), title: "Courses", detail: "", amount: -300),
                .init(id: UUID(), date: date(2026, 12, 15), title: "Café", detail: "", amount: -5),
                .init(id: UUID(), date: date(2026, 11, 20), title: "Avant la période", detail: "", amount: -50)
            ],
            expected: expected ?? [
                .init(id: "loyer", title: "Loyer", amount: -600, date: date(2026, 12, 20), kind: .charge)
            ],
            salaryAmount: 2_000
        )
    }

    func testPastBalancesAreRebuiltFromToday() {
        let result = timeline()
        XCTAssertEqual(result.today, 14)
        XCTAssertEqual(result.balances[14], 1_000)
        XCTAssertEqual(result.balances[13], 1_005)
        XCTAssertEqual(result.balances[8], 1_305)
        XCTAssertFalse(result.items.contains { $0.title == "Avant la période" })
    }

    func testLastDayBeforeSalaryMatchesBalanceAfterCharges() {
        let result = timeline()
        XCTAssertEqual(result.end, 30)
        XCTAssertEqual(result.balances[18], 1_000)
        XCTAssertEqual(result.balances[19], 400)
        XCTAssertEqual(result.balances[29], 400)
        XCTAssertEqual(result.balances[30], 2_400)
        XCTAssertFalse(result.items.contains { $0.id == BalanceTimeline.gapId })
    }

    func testDifferenceWithBalanceAfterChargesIsShown() {
        let result = timeline(afterCharges: 380)
        XCTAssertEqual(result.items.first { $0.id == BalanceTimeline.gapId }?.amount, -20)
        XCTAssertEqual(result.balances[29], 380)
    }

    func testLateChargeAndLateSalaryStayInTheFuture() {
        let result = timeline(
            expected: [.init(id: "edf", title: "EDF", amount: -600, date: date(2026, 12, 5), kind: .charge)],
            nextSalary: date(2026, 12, 12)
        )
        XCTAssertEqual(result.end, result.today + 1)
        XCTAssertEqual(result.items.first { $0.id == "edf" }?.day, result.today + 1)
        XCTAssertEqual(result.items.first { $0.id == "edf" }?.detail, "Attendu le 5 décembre")
    }

    func testSpendingLowersFollowingDaysOnly() {
        let result = timeline()
        let values = result.balances(spending: 100, on: 16)
        XCTAssertEqual(values[15], result.balances[15])
        XCTAssertEqual(values[16], result.balances[16] - 100)
        XCTAssertEqual(result.lowestDay(in: values), 19)
    }

    func testPastMonthEndsTheDayBeforeTheNextOne() {
        let result = BalanceTimeline(
            pastStart: date(2026, 11, 1), end: date(2026, 12, 1), closingBalance: 700,
            past: [
                .init(id: UUID(), date: date(2026, 11, 1), title: "Salaire", detail: "", amount: 2_000),
                .init(id: UUID(), date: date(2026, 11, 30), title: "Loyer", detail: "", amount: -600)
            ]
        )
        XCTAssertTrue(result.isPast)
        XCTAssertEqual(result.balances.count, 30)
        XCTAssertEqual(result.balances[0], 1_300)
        XCTAssertEqual(result.balances[28], 1_300)
        XCTAssertEqual(result.balances[29], 700)
        XCTAssertEqual(result.lowestDay(in: result.balances), result.today)
    }

    // MARK: - Mois

    private func operation(_ date: Date, _ amount: Double, _ type: TransactionType, category: String? = nil, savings: Bool = false) -> ChartTransactionSnapshot {
        ChartTransactionSnapshot(
            date: date, amount: amount, type: type, isHidden: false, accountIsSavings: savings,
            categoryName: category, categoryColorHex: nil, categoryIcon: nil,
            incomeSourceRaw: type == .income ? IncomeSource.salary.rawValue : nil,
            isSavingsWithdrawal: false, countsAsIncomeInTotals: type == .income && !savings, splitCategoryAmounts: []
        )
    }

    func testMonthsKeepTotalsAndClosingBalances() {
        let ranges = MonthAnalysis.ranges(
            salaryDates: [date(2026, 12, 1), date(2026, 11, 1), date(2026, 10, 1)], salaryDay: 1, count: 12
        )
        XCTAssertEqual(ranges.count, 3)
        let months = MonthAnalysis.build(
            snapshots: [
                operation(date(2026, 11, 2), 2_000, .income),
                operation(date(2026, 11, 5), 500, .expense, category: "Logement"),
                operation(date(2026, 11, 6), 200, .expense, category: "Épargne"),
                operation(date(2026, 12, 2), 100, .expense, category: "Logement"),
                operation(date(2026, 12, 3), 200, .income, savings: true)
            ],
            ranges: ranges, currentBalance: 1_000, now: date(2026, 12, 15)
        )
        // Un point par jour : 30 jours en novembre, le dernier vaut le total du mois.
        XCTAssertEqual(months[0].spentByDay.count, 30)
        XCTAssertEqual(months[0].spentByDay[4], 500)
        XCTAssertEqual(months[0].spentByDay.last, months[0].expenses)
        XCTAssertEqual(months[0].receivedByDay.last, months[0].income)
        XCTAssertEqual(months[0].balanceByDay.first, -200)
        XCTAssertEqual(months[0].balanceByDay[1], 1_800)
        XCTAssertEqual(months[0].balanceByDay.last, months[0].closingBalance)
        XCTAssertEqual(months[1].balanceByDay.count, 15)
        // Octobre, sans opération, est retiré.
        XCTAssertEqual(months.count, 2)
        XCTAssertEqual(months[0].income, 2_000)
        XCTAssertEqual(months[0].expenses, 700)
        XCTAssertEqual(months[0].savingsRate, 0.1, accuracy: 0.001)
        XCTAssertEqual(months[0].closingBalance, 1_100)
        XCTAssertEqual(months[1].closingBalance, 1_000)
        XCTAssertEqual(MonthStatistics.totals(months).first?.name, "Logement")
        XCTAssertEqual(MonthStatistics.totals(months).first?.amount, 600)
    }

    func testBankLabelsAreReadable() {
        XCTAssertEqual(BankLabel.pretty("PRLV CANAL ABONNEMENT"), "Canal Abonnement")
        XCTAssertEqual(BankLabel.pretty("VIR INST LIGUE 1+"), "Ligue 1+")
        XCTAssertEqual(BankLabel.pretty("LMW*SPLIIIT"), "Spliiit")
        XCTAssertEqual(BankLabel.pretty("F COTIS CP. AJUSTABLE"), "Cotis CP. Ajustable")
        XCTAssertEqual(BankLabel.pretty("APPLE.COM/BILL"), "Apple.com/bill")
        XCTAssertEqual(BankLabel.pretty("(FACTURE: 939384) FREE MOBILE"), "Free Mobile")
        XCTAssertEqual(BankLabel.pretty("Boulangerie Paul"), "Boulangerie Paul")
        XCTAssertEqual(BankLabel.pretty("VIREMENT"), "Virement")
        // Rien d'autre que le numéro : on garde de quoi reconnaître l'opération.
        XCTAssertEqual(BankLabel.pretty("(FACTURE: 939384)"), "Facture: 939384")
    }

    func testTodayIsEasyToReachAndNoDayIsLost() {
        for home in [0, 1, 4, 15, 29, 30] {
            let touched = stride(from: 0.0, through: 402, by: 0.5).map {
                CurveScrub.index(at: $0, width: 402, count: 31, home: home)
            }
            XCTAssertEqual(Set(touched), Set(0...30), "Tous les jours restent accessibles")
            XCTAssertEqual(touched, touched.sorted(), "Jamais de retour en arrière")
        }
        // Aujourd'hui (4e jour) est à 53,6 points du bord ; un jour en fait 13,4.
        for x in [29.0, 53, 78] { XCTAssertEqual(CurveScrub.index(at: x, width: 402, count: 31, home: 4), 4) }
        XCTAssertEqual(CurveScrub.index(at: 65, width: 402, count: 31, home: nil), 5)
        // Dernier point d'une longue courbe, collé au bord.
        XCTAssertEqual(CurveScrub.index(at: 380, width: 402, count: 49, home: 48), 48)
        // Une fois dessus, il retient un peu ; les bords restent accessibles.
        XCTAssertEqual(CurveScrub.index(at: 88, width: 402, count: 31, home: 4, isHeld: true), 4)
        XCTAssertNotEqual(CurveScrub.index(at: 88, width: 402, count: 31, home: 4), 4)
        XCTAssertEqual(CurveScrub.index(at: 0, width: 402, count: 31, home: 4, isHeld: true), 0)
    }

    func testQuickSwipeStopsOnToday() {
        func stops(_ start: Double, _ end: Double, _ velocity: Double) -> Bool {
            CurveScrub.stops(on: 4, from: start, to: end, velocity: velocity, width: 402, count: 31)
        }
        XCTAssertTrue(stops(300, 20, -900), "Dépassé dans l'élan")
        XCTAssertTrue(stops(300, 110, -600), "Presque atteint")
        XCTAssertFalse(stops(300, 20, -80), "Geste lent : le jour sous le doigt")
        XCTAssertFalse(stops(300, 220, -400), "Trop loin")
        XCTAssertFalse(stops(60, 300, 900), "Parti d'aujourd'hui")
        XCTAssertFalse(stops(200, 380, 900), "Vers l'autre côté")
    }

    func testSalaryDoesNotFlattenTheMonth() {
        XCTAssertEqual(CurveSampler.capped([800, 500, 300, 2_300], at: 3), [800, 500, 300, 860])
        // Rien à limiter : pas de salaire, ou un salaire qui ne dépasse pas le reste.
        XCTAssertEqual(CurveSampler.capped([800, 500, 300], at: nil), [800, 500, 300])
        XCTAssertEqual(CurveSampler.capped([800, 500, 300, 700], at: 3), [800, 500, 300, 700])
        // Mois plat : quelques euros d'écart ne deviennent pas une montagne.
        XCTAssertEqual(CurveSampler.capped([100, 101, 100, 2_100], at: 3), [100, 101, 100, 600])
    }

    func testDatesAndAmountsAreReadable() {
        XCTAssertEqual(CurveDates.short(date(2026, 12, 1)), "1er décembre")
        XCTAssertEqual(CurveDates.short(date(2026, 12, 21)), "21 décembre")
        XCTAssertEqual((-0.3).wholeEuros.first, "0")
    }
}

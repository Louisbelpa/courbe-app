import XCTest
import SwiftData
@testable import BanquePerso

final class RecurringForecastTests: XCTestCase {

    private typealias Operation = RecurringOverview.Operation

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func charge(_ name: String, _ amount: Double, _ date: Date, isRecurring: Bool = true, frequency: RecurrenceFrequency = .monthly) -> Operation {
        let label = RecurringChargeMatching.normalizeLabel(name)
        return Operation(amount: amount, date: date, name: name, labelKey: label, matchLabel: label, isRecurring: isRecurring, frequency: isRecurring ? frequency : nil)
    }

    private var rent: [Operation] {
        [charge("LOYER", 800, day(2026, 9, 5)), charge("LOYER", 800, day(2026, 10, 5)), charge("LOYER", 800, day(2026, 11, 5))]
    }

    // MARK: - Échéances

    func testNextDate_ReturnsToUsualDayAfterWeekendShift() {
        // Le 5 est tombé un week-end : prélevé le 7, la suivante reste prévue le 5.
        let operations = [charge("LOYER", 800, day(2026, 9, 5)), charge("LOYER", 800, day(2026, 10, 5)), charge("LOYER", 800, day(2026, 11, 7))]
        let series = RecurringOverview.buildSeries(operations, now: day(2026, 11, 20))
        XCTAssertEqual(series.count, 1)
        XCTAssertEqual(series.first?.nextDate, day(2026, 12, 5))
    }

    func testNextDate_FirstOfMonthPaidOnThe31st() {
        let operations = [charge("LOYER", 800, day(2026, 9, 1)), charge("LOYER", 800, day(2026, 10, 1)), charge("LOYER", 800, day(2026, 10, 31))]
        let series = RecurringOverview.buildSeries(operations, now: day(2026, 11, 10))
        XCTAssertEqual(series.first?.nextDate, day(2026, 12, 1))
    }

    func testTwoLoansFromSameLenderStaySeparate() {
        let operations = (7...11).flatMap { [charge("PRET BANQUE", 300, day(2026, $0, 5)), charge("PRET BANQUE", 120, day(2026, $0, 5))] }
        let series = RecurringOverview.buildSeries(operations, now: day(2026, 11, 20))
        XCTAssertEqual(series.map(\.amount), [300, 120])
        XCTAssertTrue(series.allSatisfy { $0.previousAmount == nil })
    }

    // MARK: - Hausses de tarif

    func testPriceIncrease_FoundEvenWhenNewDebitIsNotMarkedRecurring() throws {
        var operations = (8...10).map { charge("NETFLIX", 13.49, day(2026, $0, 3)) }
        operations.append(charge("NETFLIX", 15.99, day(2026, 11, 3), isRecurring: false))
        let overview = RecurringOverview(operations: operations, now: day(2026, 11, 10))
        let series = try XCTUnwrap(overview.series.first)
        XCTAssertEqual(overview.series.count, 1)
        XCTAssertEqual(series.amount, 15.99)
        XCTAssertEqual(series.previousAmount, 13.49)
        XCTAssertEqual(series.nextDate, day(2026, 12, 3))

        let alerts = SmartAlert.evaluate(overview: overview, forecast: nil, marks: ManualChargeMarks(), isFresh: true, now: day(2026, 11, 10))
        XCTAssertEqual(alerts.map(\.kind), [.priceIncrease])
        // Plus une nouvelle deux mois après.
        let later = SmartAlert.evaluate(overview: overview, forecast: nil, marks: ManualChargeMarks(), isFresh: false, now: day(2027, 1, 10))
        XCTAssertTrue(later.isEmpty)
    }

    func testNoPriceIncrease_ForVaryingBillOrOrdinaryPurchases() {
        // Facture d'énergie : montant différent chaque mois.
        let energy = [charge("ENERGIE", 60, day(2026, 9, 10)), charge("ENERGIE", 72, day(2026, 10, 10)), charge("ENERGIE", 85, day(2026, 11, 10))]
        // Abonnement et achats chez le même marchand.
        var shop = (8...10).map { charge("AMAZON", 6.99, day(2026, $0, 4)) }
        shop += [charge("AMAZON", 8.50, day(2026, 11, 4), isRecurring: false), charge("AMAZON", 34, day(2026, 10, 20), isRecurring: false)]
        let series = RecurringOverview.buildSeries(energy + shop, now: day(2026, 11, 15))
        XCTAssertEqual(series.count, 2)
        XCTAssertTrue(series.allSatisfy { $0.increase == nil })
    }

    // MARK: - Solde après charges quand le prix change

    @MainActor
    private func remaining(_ rows: [(name: String, amount: Double, monthsAgo: Int, isRecurring: Bool)]) -> RecurringData {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let transactions = rows.map { row in
            Transaction(amount: row.amount, date: cal.date(byAdding: .month, value: -row.monthsAgo, to: today)!, type: .expense,
                        merchant: row.name, isRecurrent: row.isRecurring, recurrenceFrequency: row.isRecurring ? .monthly : nil)
        }
        return DashboardRecurringEngine.compute(
            allTransactions: transactions.sorted { $0.date > $1.date }, currentAccountIds: [],
            periodStart: cal.date(byAdding: .day, value: -10, to: today)!, periodEnd: .distantFuture, profileId: UUID()
        )
    }

    @MainActor
    func testNewPrice_PaysTheChargeAndReplacesOldAmount() {
        // Payée au nouveau prix, pas marquée récurrente.
        let paid = remaining([("NETFLIX", 13.49, 2, true), ("NETFLIX", 13.49, 1, true), ("NETFLIX", 15.99, 0, false)])
        XCTAssertEqual(paid.remaining, 0)
        XCTAssertEqual(paid.chargesPerMonth, 15.99)
        // Le mois suivant, avant le prélèvement : c'est le nouveau prix qui est attendu.
        let next = remaining([("NETFLIX", 13.49, 3, true), ("NETFLIX", 13.49, 2, true), ("NETFLIX", 15.99, 1, false)])
        XCTAssertEqual(next.remaining, 15.99)
        // Les deux tarifs marqués : un seul compte.
        let marked = remaining([("NETFLIX", 13.49, 2, true), ("NETFLIX", 13.49, 1, true), ("NETFLIX", 15.99, 0, true)])
        XCTAssertEqual(marked.remaining, 0)
        XCTAssertEqual(marked.chargesPerMonth, 15.99)
    }

    @MainActor
    func testNewPrice_KeepsSeparateChargesAndIgnoresUnrelatedPurchase() {
        let loans = remaining([("PRET BANQUE", 300, 2, true), ("PRET BANQUE", 120, 2, true), ("PRET BANQUE", 300, 1, true), ("PRET BANQUE", 120, 1, true)])
        XCTAssertEqual(loans.remaining, 420)
        let shop = remaining([("AMAZON", 6.99, 2, true), ("AMAZON", 6.99, 1, true), ("AMAZON", 34, 0, false)])
        XCTAssertEqual(shop.remaining, 6.99)
        // Facture dont le montant varie chaque mois.
        let energy = remaining([("ENERGIE", 60, 3, true), ("ENERGIE", 72, 2, false), ("ENERGIE", 85, 1, false), ("ENERGIE", 78, 0, false)])
        XCTAssertEqual(energy.remaining, 0)
        XCTAssertEqual(energy.chargesPerMonth, 78)
    }

    // MARK: - Calcul commun à l'accueil et à l'écran Charges

    /// Charges débitée, en attente et à venir, plus un remboursement attendu.
    @MainActor
    private func mixedPeriod(pendingDaysAgo: Int = 1) -> (transactions: [Transaction], start: Date) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func date(_ days: Int) -> Date { cal.date(byAdding: .day, value: -days, to: today)! }
        func marked(_ name: String, _ amount: Double, _ frequency: RecurrenceFrequency = .monthly) -> Transaction {
            Transaction(amount: amount, date: date(32), type: .expense, merchant: name, isRecurrent: true, recurrenceFrequency: frequency)
        }
        let waiting = Transaction(amount: 30, date: date(pendingDaysAgo), type: .expense, merchant: "SALLE SPORT")
        waiting.bankTransactionStatus = "PDNG"
        let refund = Transaction(amount: 25, date: date(32), type: .income, incomeSource: .refund, merchant: "MUTUELLE",
                                 isRecurrent: true, recurrenceFrequency: .monthly)
        let all = [
            Transaction(amount: 50, date: date(2), type: .expense, merchant: "ENERGIE"), waiting,
            marked("ENERGIE", 50), marked("SALLE SPORT", 30), marked("ASSURANCE", 100, .yearly), refund,
        ]
        return (all.sorted { $0.date > $1.date }, date(10))
    }

    @MainActor
    func testRecurringCharges_HomeAndChargesScreenAgree() {
        let profileId = UUID()
        let (transactions, start) = mixedPeriod()
        let home = DashboardRecurringEngine.compute(
            allTransactions: transactions, currentAccountIds: [], periodStart: start, periodEnd: .distantFuture, profileId: profileId
        )
        let screen = RecurringCharges(transactions: transactions, periodStart: start, periodEnd: .distantFuture, profileId: profileId)
        let marks = ManualChargeMarks()
        XCTAssertEqual(screen.paidIds(marks: marks).count, 1)
        XCTAssertEqual(screen.pendingIds(marks: marks).count, 1)
        XCTAssertEqual(home.remaining, 8.33, accuracy: 0.001, "Seule l'assurance reste à venir")
        XCTAssertEqual(screen.remaining(of: screen.charges, marks: marks), home.remaining)
        XCTAssertEqual(screen.remaining(of: screen.refunds, marks: marks), home.refundsRemaining)
        XCTAssertEqual(home.refundsRemaining, 25)
        XCTAssertEqual(RecurringCharges.total(screen.charges), home.chargesPerMonth)
    }

    @MainActor
    func testRecurringCharges_ForgottenPendingOperationSettlesNothing() {
        let (transactions, start) = mixedPeriod(pendingDaysAgo: 60)
        let screen = RecurringCharges(transactions: transactions, periodStart: start, periodEnd: .distantFuture, profileId: UUID())
        XCTAssertTrue(screen.pendingIds(marks: ManualChargeMarks()).isEmpty)
        XCTAssertEqual(screen.remaining(of: screen.charges, marks: ManualChargeMarks()), 38.33, accuracy: 0.001)
    }

    func testManualMarks_CancelledCheckDoesNotHideTheRealDebit() {
        let id = UUID()
        var marks = ManualChargeMarks()
        marks.toggle(id, isPaid: false, isBooked: false)
        XCTAssertEqual(marks.paid, [id])
        marks.toggle(id, isPaid: true, isBooked: false)
        XCTAssertEqual(marks, ManualChargeMarks(), "Coche annulée : le vrai prélèvement doit pouvoir être reconnu")
        // Débit trouvé par l'app, mais refusé à la main, puis accepté de nouveau.
        marks.toggle(id, isPaid: true, isBooked: true)
        XCTAssertEqual(marks.unpaid, [id])
        marks.toggle(id, isPaid: false, isBooked: true)
        XCTAssertEqual(marks, ManualChargeMarks())
    }

    // MARK: - Alertes

    func testMissingCharge_OnlyWhenSyncIsRecent() {
        let overview = RecurringOverview(operations: rent, now: day(2026, 12, 12))
        func kinds(isFresh: Bool, marks: ManualChargeMarks = ManualChargeMarks(), now: Date) -> [SmartAlert.Kind] {
            SmartAlert.evaluate(overview: overview, forecast: nil, marks: marks, isFresh: isFresh, now: now).map(\.kind)
        }
        XCTAssertEqual(kinds(isFresh: true, now: day(2026, 12, 12)), [.missingCharge])
        XCTAssertEqual(kinds(isFresh: true, now: day(2026, 12, 8)), [], "Quelques jours de retard sont normaux")
        XCTAssertEqual(kinds(isFresh: false, now: day(2026, 12, 12)), [])
        let paid = ManualChargeMarks(paid: overview.series[0].memberIds)
        XCTAssertEqual(kinds(isFresh: true, marks: paid, now: day(2026, 12, 12)), [], "Cochée à la main")
    }

    func testRepeatedDebitAndStoppedSubscription() {
        let twice = RecurringOverview(operations: rent + [charge("LOYER", 800, day(2026, 11, 8))], now: day(2026, 11, 10))
        XCTAssertEqual(twice.series.first?.repeatedOn, day(2026, 11, 8))
        let stopped = RecurringOverview(operations: rent, now: day(2027, 2, 15))
        XCTAssertTrue(stopped.active.isEmpty)
        XCTAssertEqual(stopped.charges.count, 1)
    }

    // MARK: - Prévision

    private func forecast(_ operations: [Operation], balance: Double, now: Date, marks: ManualChargeMarks = ManualChargeMarks()) -> RecurringForecast {
        RecurringForecast(
            overview: RecurringOverview(operations: operations, now: now),
            startingBalance: balance,
            nextSalary: day(2026, 12, 28),
            periodStart: day(2026, 11, 28),
            horizon: day(2027, 1, 10),
            marks: marks,
            now: now
        )
    }

    func testForecast_RunningBalanceAndLowAlert() {
        var salary = charge("SALAIRE", 2_000, day(2026, 11, 28), isRecurring: false)
        salary.isIncome = true
        salary.isSalary = true
        let now = day(2026, 12, 1)
        let result = forecast(rent + [salary], balance: 500, now: now)
        XCTAssertEqual(result.days.map(\.date), [day(2026, 12, 5), day(2026, 12, 28), day(2027, 1, 5)])
        XCTAssertEqual(result.days.map(\.balance), [-300, 1_700, 900])
        XCTAssertEqual(result.lowestBeforeSalary?.balance, -300)
        XCTAssertEqual(result.balance(on: day(2026, 12, 4)), 500)
        let alerts = SmartAlert.evaluate(overview: RecurringOverview(operations: rent, now: now), forecast: result, marks: ManualChargeMarks(), isFresh: true, now: now)
        XCTAssertEqual(alerts.map(\.kind), [.lowBalance])
    }

    func testForecast_LateChargeCountsTodayUnlessTickedByHand() {
        let now = day(2026, 12, 8)
        let late = forecast(rent, balance: 1_000, now: now)
        XCTAssertEqual(late.days.first?.date, now)
        XCTAssertEqual(late.days.first?.events.first?.isLate, true)
        let ids = Set(rentIds(late))
        XCTAssertFalse(ids.isEmpty)

        let operations = rent
        let ticked = forecast(operations, balance: 1_000, now: now, marks: ManualChargeMarks(paid: Set(operations.map(\.id))))
        XCTAssertEqual(ticked.days.map(\.date), [day(2027, 1, 5)])
    }

    private func rentIds(_ forecast: RecurringForecast) -> [String] { forecast.days.flatMap(\.events).map(\.id) }

    // MARK: - Budget par jour

    func testDailyBudget() {
        let budget = DailyBudget(available: 300, nextSalary: day(2026, 12, 28), now: day(2026, 12, 18))
        XCTAssertEqual(budget.daysLeft, 10)
        XCTAssertEqual(budget.perDay, 30)

        let late = DailyBudget(available: 300, nextSalary: day(2026, 12, 28), now: day(2026, 12, 30))
        XCTAssertTrue(late.isSalaryLate)
        XCTAssertEqual(late.perDay, 300)
        XCTAssertEqual(DailyBudget(available: -50, nextSalary: day(2026, 12, 28), now: day(2026, 12, 18)).perDay, 0)
    }

    func testExpectedNextSalary_FallsBackToConfiguredDay() {
        XCTAssertEqual(SalaryDetection.expectedNextSalary(dates: [], salaryDay: 28, now: day(2026, 12, 10)), day(2026, 12, 28))
        XCTAssertEqual(SalaryDetection.expectedNextSalary(dates: [], salaryDay: 5, now: day(2026, 12, 10)), day(2027, 1, 5))
    }

    // MARK: - Compte joint

    func testSharedSettlement() {
        var config = SharedAccountConfig()
        config.firstName = "Alice"
        config.secondName = "Benoît Durand"
        func deposit(_ name: String, _ total: Double) -> SharedDeposit {
            SharedDeposit(label: RecurringChargeMatching.normalizeLabel(name), name: name, total: total, count: 1)
        }
        let deposits = [deposit("VIR ALICE MARTIN", 900), deposit("VIR M DURAND BENOIT", 600), deposit("REMBOURSEMENT CPAM", 40)]
        XCTAssertNil(config.owner(ofLabel: deposits[2].label))
        XCTAssertEqual(SharedSettlement(deposits: deposits, config: config).secondOwesFirst, 150)

        config.firstPercent = 60
        XCTAssertTrue(SharedSettlement(deposits: deposits, config: config).isBalanced)
        config.assignments[deposits[0].label] = .ignored
        XCTAssertEqual(SharedSettlement(deposits: deposits, config: config).firstTotal, 0)
    }

    // MARK: - Lecture en base

    @MainActor
    func testLoad_IgnoresSavingsAndHiddenAndEndedSeries() async throws {
        let container = try makeEmptyContainer()
        let context = container.mainContext
        let profileId = UUID()
        let savings = Account(name: "Livret A", isSavings: true)
        context.insert(savings)
        let date = Date().addingTimeInterval(-5 * 86_400)
        func add(_ merchant: String, account: Account? = nil, isHidden: Bool = false) -> Transaction {
            let tx = Transaction(amount: 20, date: date, type: .expense, merchant: merchant, isRecurrent: true, recurrenceFrequency: .monthly, account: account, isHidden: isHidden)
            context.insert(tx)
            return tx
        }
        _ = add("SALLE DE SPORT")
        _ = add("VERSEMENT", account: savings)
        _ = add("ANCIEN FORFAIT", isHidden: true)
        let ended = add("MAGAZINE")
        RecurrenceEndStore.setEndDate(date.addingTimeInterval(-86_400), for: ended, profileId: profileId)
        defer { UserDefaults.standard.removeObject(forKey: ProfileStore.defaultsKey("recurrenceEndDates", profileId: profileId)) }
        context.safeSave()

        let overview = await RecurringOverview.load(container: container, profileId: profileId)
        XCTAssertEqual(overview.series.map(\.name), ["SALLE DE SPORT"])
    }
}

import XCTest
@testable import BanquePerso

final class BanquePersoTests: XCTestCase {

    // MARK: - SalaryDetection

    func testLooksLikeSalary_WithSalaireKeyword_ReturnsTrue() {
        XCTAssertTrue(SalaryDetection.looksLikeSalary(label: "SALAIRE OCTOBRE 2024"))
        XCTAssertTrue(SalaryDetection.looksLikeSalary(label: "Virement paie"))
        XCTAssertTrue(SalaryDetection.looksLikeSalary(label: "remuneration"))
    }

    func testLooksLikeSalary_WithUnrelatedLabel_ReturnsFalse() {
        XCTAssertFalse(SalaryDetection.looksLikeSalary(label: "Courses Carrefour"))
        XCTAssertFalse(SalaryDetection.looksLikeSalary(label: "Remboursement sécu"))
    }

    func testIsLikelySalary_WithMatchingPattern_ReturnsTrue() {
        let patterns = ["SOCIETE ACME CONSEIL", "VIREMENT EMPLOYEUR"]
        XCTAssertTrue(SalaryDetection.isLikelySalary(label: "Virement Societe Acme Conseil", patterns: patterns))
    }

    func testIsLikelySalary_WithEmptyPatterns_ReturnsFalse() {
        XCTAssertFalse(SalaryDetection.isLikelySalary(label: "Salaire", patterns: []))
    }

    // MARK: - Date (SalaryPeriod)

    func testStartOfSalaryPeriod_SalaryDay1_ReturnsFirstOfMonth() {
        let cal = Calendar.current
        guard let midMonth = cal.date(from: DateComponents(year: 2024, month: 2, day: 15)) else {
            XCTFail("Invalid date"); return
        }
        let start = midMonth.startOfSalaryPeriod(salaryDay: 1)
        let comps = cal.dateComponents([.year, .month, .day], from: start)
        XCTAssertEqual(comps.day, 1)
        XCTAssertEqual(comps.month, 2)
        XCTAssertEqual(comps.year, 2024)
    }

    func testStartOfSalaryPeriod_SalaryDay25_WhenDayAfter25_Returns25SameMonth() {
        let cal = Calendar.current
        guard let date = cal.date(from: DateComponents(year: 2024, month: 3, day: 28)) else {
            XCTFail("Invalid date"); return
        }
        let start = date.startOfSalaryPeriod(salaryDay: 25)
        let comps = cal.dateComponents([.year, .month, .day], from: start)
        XCTAssertEqual(comps.day, 25)
        XCTAssertEqual(comps.month, 3)
    }

    func testStartOfSalaryPeriod_SalaryDay25_WhenDayBefore25_Returns25PreviousMonth() {
        let cal = Calendar.current
        guard let date = cal.date(from: DateComponents(year: 2024, month: 3, day: 10)) else {
            XCTFail("Invalid date"); return
        }
        let start = date.startOfSalaryPeriod(salaryDay: 25)
        let comps = cal.dateComponents([.year, .month, .day], from: start)
        XCTAssertEqual(comps.day, 25)
        XCTAssertEqual(comps.month, 2)
    }

    func testEndOfSalaryPeriod_IsOneMonthAfterStart() {
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: 2024, month: 1, day: 25)) else {
            XCTFail("Invalid date"); return
        }
        let end = start.endOfSalaryPeriod(salaryDay: 25)
        let comps = cal.dateComponents([.year, .month, .day], from: end)
        XCTAssertEqual(comps.day, 25)
        XCTAssertEqual(comps.month, 2)
    }

    // MARK: - CurrencyFormatter (Double extension)

    func testCurrencyFormatted_FormatsInEuros() {
        let formatted = 1234.56.currencyFormatted
        XCTAssertTrue(formatted.contains("1") && formatted.contains("234"))
        XCTAssertTrue(formatted.contains("€") || formatted.contains("EUR") || formatted.contains("€"))
    }

    func testCurrencyFormatted_Zero() {
        let formatted = 0.0.currencyFormatted
        XCTAssertFalse(formatted.isEmpty)
    }

    func testCompactChartCurrency_Thousands() {
        let s = 5000.0.compactChartCurrency
        XCTAssertTrue(s.contains("5") && s.contains("k"))
    }

    // MARK: - Cache / derived data consistency (sanity)

    func testPeriodRangesConsistency_StartBeforeEnd() {
        let cal = Calendar.current
        var start = cal.date(from: DateComponents(year: 2024, month: 1, day: 25))!
        for _ in 0..<3 {
            let end = start.endOfSalaryPeriod(salaryDay: 25)
            XCTAssertGreaterThan(end, start)
            start = cal.date(byAdding: .month, value: -1, to: start)!
        }
    }

    // MARK: - Transaction.monthlyEquivalentAmount

    func testMonthlyEquivalentAmount_Weekly() {
        let tx = Transaction(amount: 100, date: .now, note: "", type: .expense, isRecurrent: true, recurrenceFrequency: .weekly)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 100 * (52.0 / 12.0), accuracy: 0.0001)
    }

    func testMonthlyEquivalentAmount_Monthly() {
        let tx = Transaction(amount: 200, date: .now, note: "", type: .expense, isRecurrent: true, recurrenceFrequency: .monthly)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 200, accuracy: 0.0001)
    }

    func testMonthlyEquivalentAmount_Quarterly() {
        let tx = Transaction(amount: 300, date: .now, note: "", type: .expense, isRecurrent: true, recurrenceFrequency: .quarterly)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 300 / 3.0, accuracy: 0.0001)
    }

    func testMonthlyEquivalentAmount_Yearly_WithDivisor() {
        let tx = Transaction(
            amount: 1200,
            date: .now,
            note: "",
            type: .expense,
            isRecurrent: true,
            recurrenceFrequency: .yearly,
            recurrenceDivisor: 2
        )
        // 1200 / 12 = 100, puis divisé par 2 (charge partagée)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 50, accuracy: 0.0001)
    }

    func testMonthlyEquivalentAmount_RecurringRefund() {
        let tx = Transaction(amount: 90, date: .now, note: "", type: .income, incomeSource: .refund, isRecurrent: true, recurrenceFrequency: .quarterly)
        XCTAssertTrue(tx.isRecurringRefund)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 30, accuracy: 0.0001)
    }

    func testMonthlyEquivalentAmount_RecurringNonRefundIncomeIsZero() {
        let tx = Transaction(amount: 2500, date: .now, note: "", type: .income, incomeSource: .salary, isRecurrent: true, recurrenceFrequency: .monthly)
        XCTAssertFalse(tx.isRecurringRefund)
        XCTAssertEqual(tx.monthlyEquivalentAmount, 0, accuracy: 0.0001)
    }

    // MARK: - TransactionClassifier

    func testTransactionClassifier_ExpenseCategoryFromWording() {
        let catFood = TransactionClassifier.suggestExpenseCategoryName(wording: "Courses Carrefour", rawWording: nil)
        XCTAssertEqual(catFood, "Alimentation")

        let catRestaurant = TransactionClassifier.suggestExpenseCategoryName(wording: "Restaurant McDo Paris", rawWording: nil)
        XCTAssertEqual(catRestaurant, "Restaurants")

        let catOther = TransactionClassifier.suggestExpenseCategoryName(wording: "Paiement inconnu", rawWording: nil)
        XCTAssertEqual(catOther, "Autres")
    }

    func testTransactionClassifier_IncomeSource() {
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "Salaire Octobre 2024"), .salary)
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "Remboursement CPAM"), .refund)
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "Facture mission freelance"), .freelance)
        XCTAssertNil(TransactionClassifier.suggestIncomeSource(label: "Cadeau anniversaire"))
    }

    // MARK: - SalaryDetection dates from income

    func testSalaryDatesIncludingAutoDetected_UsesExplicitAndAuto() {
        let cal = Calendar.current
        let d1 = cal.date(from: DateComponents(year: 2024, month: 2, day: 25))!
        let d2 = cal.date(from: DateComponents(year: 2024, month: 3, day: 25))!

        let explicitSalary = Transaction(
            amount: 3000,
            date: d1,
            note: "Salaire février",
            type: .income,
            incomeSource: .salary,
            merchant: "Employeur",
            isRecurrent: false
        )

        let autoDetected = Transaction(
            amount: 3200,
            date: d2,
            note: "Virement salaire mars",
            type: .income,
            incomeSource: .other,
            merchant: "Employeur",
            isRecurrent: false
        )

        let dates = SalaryDetection.salaryDatesIncludingAutoDetected(from: [explicitSalary, autoDetected])
        XCTAssertEqual(dates.count, 2)
        XCTAssertEqual(dates.first, cal.startOfDay(for: d2))
        XCTAssertEqual(dates.last, cal.startOfDay(for: d1))
    }
}

// MARK: - Thèmes

final class AccentThemeTests: XCTestCase {
    func testRemovedThemeFallsBackToClosestOne() {
        XCTAssertEqual(AccentTheme.resolve("ardoise"), .encre)
        XCTAssertEqual(AccentTheme.resolve("minuit"), .minuit)
        XCTAssertEqual(AccentTheme.resolve("inconnu"), .foret)
        XCTAssertEqual(AccentTheme.resolve(nil), .foret)
    }
}

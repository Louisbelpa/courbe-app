import XCTest
@testable import BanquePerso

final class CurrencyServiceTests: XCTestCase {

    func testConvertSameCurrency() {
        let result = CurrencyService.convert(100, from: .eur, to: .eur)
        XCTAssertEqual(result, 100, accuracy: 0.01)
    }

    func testConvertEURtoUSD() {
        let result = CurrencyService.convert(100, from: .eur, to: .usd)
        XCTAssertGreaterThan(result, 100) // EUR → USD taux > 1
    }

    func testConvertUSDtoEUR() {
        let result = CurrencyService.convert(100, from: .usd, to: .eur)
        XCTAssertLessThan(result, 100)
    }

    func testRoundTrip() {
        let original = 100.0
        let usd = CurrencyService.convert(original, from: .eur, to: .usd)
        let backToEur = CurrencyService.convert(usd, from: .usd, to: .eur)
        XCTAssertEqual(backToEur, original, accuracy: 0.01)
    }

    func testFormatEUR() {
        let formatted = CurrencyService.format(1234.56, currency: .eur)
        XCTAssertTrue(formatted.contains("1") && formatted.contains("234"))
    }

    func testDefaultCurrencyIsEUR() {
        XCTAssertEqual(CurrencyService.defaultCurrency, .eur)
    }

    func testCurrencySymbols() {
        XCTAssertEqual(CurrencyService.CurrencyCode.eur.symbol, "€")
        XCTAssertEqual(CurrencyService.CurrencyCode.usd.symbol, "$")
        XCTAssertEqual(CurrencyService.CurrencyCode.gbp.symbol, "£")
        XCTAssertEqual(CurrencyService.CurrencyCode.chf.symbol, "CHF")
    }

    func testAllCurrenciesHaveNames() {
        for currency in CurrencyService.CurrencyCode.allCases {
            XCTAssertFalse(currency.name.isEmpty, "\(currency.rawValue) devrait avoir un nom")
        }
    }
}

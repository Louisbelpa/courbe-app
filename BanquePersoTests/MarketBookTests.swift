import XCTest
@testable import BanquePerso

/// Lignes de bourse au cours du jour (titres et montants inventés).
final class MarketBookTests: XCTestCase {
    private let isin = "FR0000000001"
    private let monday = Date(timeIntervalSince1970: 1_798_444_800)
    private var tuesday: Date { monday.addingTimeInterval(86_400) }

    private func position(quantity: Double = 10, price: Double = 50, isin: String? = "FR0000000001") -> FinaryPosition {
        FinaryPosition(
            id: "1", securityName: "Fonds test", symbol: nil, isin: isin, securityType: nil,
            quantity: quantity, currentPrice: price, buyingPrice: 40, valuation: quantity * price,
            unrealizedPnl: quantity * (price - 40), unrealizedPnlRate: (price - 40) / 40
        )
    }

    /// Compte de 600 € : 10 parts à 50 € et 100 € d'espèces.
    private func book() -> MarketBook {
        var book = MarketBook()
        book.receive(balance: 600, accountId: "a", now: monday)
        book.receive(positions: [position()], gain: 100, buyingValue: 400, accountId: "a", now: monday)
        return book
    }

    func testQuoteUpdatesValueAndGainButKeepsCash() throws {
        var book = book()
        book.quotes[isin] = MarketQuote(price: 55, date: tuesday)
        let valued = try XCTUnwrap(book.valued("a"))
        XCTAssertEqual(valued.balance, 650, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(valued.gain), 150, accuracy: 0.001)
        XCTAssertEqual(valued.positions[0].unrealizedPnlRate, 0.375, accuracy: 0.0001)
        XCTAssertEqual(valued.positions[0].quotedAt, tuesday)

        // Relire Finary sans rien de neuf n'ajoute pas la hausse une seconde fois.
        book.receive(balance: 600, accountId: "a", now: tuesday)
        XCTAssertEqual(try XCTUnwrap(book.valued("a")).balance, 650, accuracy: 0.001)
    }

    func testOldOrAbsurdQuoteKeepsFinaryValue() throws {
        var book = book()
        book.quotes[isin] = MarketQuote(price: 55, date: monday.addingTimeInterval(-3 * 86_400))
        XCTAssertEqual(try XCTUnwrap(book.valued("a")).balance, 600, accuracy: 0.001)
        book.quotes[isin] = MarketQuote(price: 5, date: tuesday)
        XCTAssertEqual(try XCTUnwrap(book.valued("a")).balance, 600, accuracy: 0.001)
        XCTAssertNil(try XCTUnwrap(book.valued("a")).positions[0].quotedAt)
    }

    func testNewFinaryAmountWinsUntilLinesAreRead() throws {
        var book = book()
        book.quotes[isin] = MarketQuote(price: 55, date: tuesday)
        book.receive(balance: 1_150, accountId: "a", now: tuesday)
        XCTAssertEqual(try XCTUnwrap(book.valued("a")).balance, 1_150, accuracy: 0.001)

        book.receive(positions: [position(quantity: 20, price: 52.5)], gain: 250, buyingValue: 800, accountId: "a", now: tuesday)
        XCTAssertEqual(try XCTUnwrap(book.valued("a")).balance, 1_200, accuracy: 0.001)
        XCTAssertEqual(book.accounts["a"]?.quantitiesSince, tuesday)
    }

    func testOnlyIsinsAreSentToQuoteService() {
        var book = book()
        book.receive(positions: [position(), position(isin: nil), position(isin: "INTERNE")], gain: nil, buyingValue: nil, accountId: "a")
        XCTAssertEqual(book.isins(of: ["a", "inconnu"]), [isin])
    }

    func testQuoteAnswers() throws {
        let search = Data(#"{"quotes":[{"symbol":"TEST.L"},{"symbol":"TEST.F"},{"symbol":"TEST.PA"}]}"#.utf8)
        XCTAssertEqual(MarketQuoteService.parseSymbols(search), ["TEST.PA", "TEST.F", "TEST.L"])
        XCTAssertNil(MarketQuoteService.parseSymbols(Data("panne".utf8)))

        func chart(_ currency: String) -> Data {
            Data(#"{"chart":{"result":[{"meta":{"currency":"\#(currency)","regularMarketPrice":55,"regularMarketTime":1798444800}}]}}"#.utf8)
        }
        XCTAssertEqual(MarketQuoteService.parseQuote(chart("EUR")), MarketQuote(price: 55, date: monday))
        XCTAssertNil(MarketQuoteService.parseQuote(chart("USD")))
    }
}

import XCTest
@testable import BanquePerso

final class TransactionClassifierTests: XCTestCase {

    // MARK: - Catégorisation dépenses

    func testAlimentationKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "CARREFOUR CITY PARIS"), "Alimentation")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "LIDL FRANCE"), "Alimentation")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "PICARD SURGELES"), "Alimentation")
    }

    func testRestaurantsKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "MCDO PARIS 12"), "Restaurants")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "UBER EATS"), "Restaurants")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "DELIVEROO"), "Restaurants")
    }

    func testTransportKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "SNCF INTERNET"), "Transport")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "PARKING INDIGO"), "Transport")
    }

    func testLogementKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "EDF ELECTRICITE"), "Logement")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "LOYER MARS 2025"), "Logement")
    }

    func testSanteKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "PHARMACIE LAFAYETTE"), "Santé")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "DOCTOLIB SAS"), "Santé")
    }

    func testLoisirsKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "NETFLIX.COM"), "Loisirs")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "SPOTIFY AB"), "Loisirs")
    }

    func testShoppingKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "AMAZON EU SARL"), "Shopping")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "FNAC ONLINE"), "Shopping")
    }

    func testAbonnementsKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "ORANGE MOBILE"), "Abonnements")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "FREE MOBILE"), "Abonnements")
    }

    func testVoyagesKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "AIRBNB PARIS"), "Voyages")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "BOOKING.COM"), "Voyages")
    }

    func testEpargneKeywords() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "VIREMENT EPARGNE"), "Épargne")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "LIVRET A"), "Livret")
    }

    func testUnknownReturnAutres() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "QWERTY UNKNOWN"), "Autres")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: ""), "Autres")
    }

    func testRawWordingFallback() {
        XCTAssertEqual(
            TransactionClassifier.suggestExpenseCategoryName(wording: "PAIEMENT CB", rawWording: "CARREFOUR CITY"),
            "Alimentation"
        )
    }

    func testCaseInsensitive() {
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "carrefour"), "Alimentation")
        XCTAssertEqual(TransactionClassifier.suggestExpenseCategoryName(wording: "CARREFOUR"), "Alimentation")
    }

    // MARK: - Sources de revenu

    func testSalarySource() {
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "VIREMENT SALAIRE MARS"), .salary)
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "PAIE ENTREPRISE"), .salary)
    }

    func testRefundSource() {
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "REMBOURSEMENT SECU"), .refund)
    }

    func testFreelanceSource() {
        XCTAssertEqual(TransactionClassifier.suggestIncomeSource(label: "FACTURE MISSION DEV"), .freelance)
    }

    func testUnknownIncomeSource() {
        XCTAssertNil(TransactionClassifier.suggestIncomeSource(label: "VIREMENT INCONNU"))
    }
}

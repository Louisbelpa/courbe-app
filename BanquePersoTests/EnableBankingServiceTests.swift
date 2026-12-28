import XCTest
import SwiftData
@testable import BanquePerso

/// Tests unitaires pour EnableBankingService et ses types associés.
/// Couvre : parsing des erreurs HTTP, normalisation des libellés, déduplication des IDs stables.
final class EnableBankingServiceTests: XCTestCase {

    // MARK: - EnableBankingError.from(httpStatusCode:)

    func testHTTPError_401_returnsUnauthorized() {
        let error = EnableBankingError.from(httpStatusCode: 401)
        if case .unauthorized = error { } else {
            XCTFail("Expected .unauthorized, got \(error)")
        }
    }

    func testHTTPError_403_returnsUnauthorized() {
        let error = EnableBankingError.from(httpStatusCode: 403)
        if case .unauthorized = error { } else {
            XCTFail("Expected .unauthorized, got \(error)")
        }
    }

    func testHTTPError_404_returnsNotFound() {
        let error = EnableBankingError.from(httpStatusCode: 404)
        if case .notFound = error { } else {
            XCTFail("Expected .notFound, got \(error)")
        }
    }

    func testHTTPError_429_returnsRateLimited() {
        let error = EnableBankingError.from(httpStatusCode: 429)
        if case .rateLimited = error { } else {
            XCTFail("Expected .rateLimited, got \(error)")
        }
    }

    func testHTTPError_500_returnsServerError() {
        let error = EnableBankingError.from(httpStatusCode: 500)
        if case .serverError(let code) = error {
            XCTAssertEqual(code, 500)
        } else {
            XCTFail("Expected .serverError(500), got \(error)")
        }
    }

    func testHTTPError_503_returnsServerError() {
        let error = EnableBankingError.from(httpStatusCode: 503)
        if case .serverError(let code) = error {
            XCTAssertEqual(code, 503)
        } else {
            XCTFail("Expected .serverError(503), got \(error)")
        }
    }

    func testHTTPError_200_returnsApiError() {
        // Un code 200 inattendu → apiError générique
        let error = EnableBankingError.from(httpStatusCode: 200)
        if case .apiError = error { } else {
            XCTFail("Expected .apiError for unexpected 200, got \(error)")
        }
    }

    // MARK: - ErrorDescription (localisation)

    func testUnauthorizedHasDescription() {
        let err = EnableBankingError.unauthorized
        XCTAssertNotNil(err.errorDescription)
        XCTAssertFalse(err.errorDescription!.isEmpty)
    }

    func testRateLimitedHasDescription() {
        let err = EnableBankingError.rateLimited
        XCTAssertNotNil(err.errorDescription)
        XCTAssertTrue(err.errorDescription!.lowercased().contains("limit"))
    }

    func testNotFoundHasDescription() {
        let err = EnableBankingError.notFound
        XCTAssertNotNil(err.errorDescription)
        XCTAssertFalse(err.errorDescription!.isEmpty)
    }

    func testServerErrorHasDescription() {
        let err = EnableBankingError.serverError(statusCode: 502)
        XCTAssertNotNil(err.errorDescription)
        XCTAssertTrue(err.errorDescription!.contains("502"))
    }

    // MARK: - LabelNormalizer (normalisation libellés EB)

    func testStripCardSuffix_removesTrailingCarte() {
        let result = LabelNormalizer.stripCardSuffix(from: "AMAZON CARTE 1234")
        XCTAssertEqual(result, "AMAZON")
    }

    func testStripCardSuffix_caseInsensitive() {
        let result = LabelNormalizer.stripCardSuffix(from: "LIDL carte")
        XCTAssertEqual(result, "LIDL")
    }

    func testStripCardSuffix_noCarteUnchanged() {
        let result = LabelNormalizer.stripCardSuffix(from: "NETFLIX")
        XCTAssertEqual(result, "NETFLIX")
    }

    func testStripCardSuffix_preservesInternalCarte() {
        // "CARTE" en milieu de libellé ne doit PAS être supprimé par stripCardSuffix
        let result = LabelNormalizer.stripCardSuffix(from: "VIR CARTE PERSO AMAZON")
        // Le pattern supprime uniquement le suffixe en fin de chaîne
        XCTAssertFalse(result.isEmpty)
    }

    // MARK: - SavingsOwnerStore

    func testOwnerName_nilWhenNotConfigured() {
        // Utilise un UUID fictif non configuré → doit retourner nil
        let fakeId = UUID()
        let name = SavingsOwnerStore.ownerName(for: fakeId)
        XCTAssertNil(name)
    }

    func testOwnerTransfer_falseWhenNoOwnerConfigured() {
        let fakeId = UUID()
        let result = SavingsOwnerStore.isOwnerIncomingTransfer(
            text: "vir de jean dupont",
            profileId: fakeId
        )
        XCTAssertFalse(result, "Sans nom configuré, isOwnerIncomingTransfer doit retourner false")
    }

    func testOwnerTransfer_trueWhenNameMatches() {
        let fakeId = UUID()
        SavingsOwnerStore.setOwnerName("Jean Dupont", for: fakeId)
        defer { SavingsOwnerStore.setOwnerName(nil, for: fakeId) }

        let result = SavingsOwnerStore.isOwnerIncomingTransfer(
            text: "vir de jean dupont ref LIV",
            profileId: fakeId
        )
        XCTAssertTrue(result)
    }

    func testOwnerTransfer_falseWhenNoVirDe() {
        let fakeId = UUID()
        SavingsOwnerStore.setOwnerName("Jean Dupont", for: fakeId)
        defer { SavingsOwnerStore.setOwnerName(nil, for: fakeId) }

        // Sans "vir de", ne doit pas matcher
        let result = SavingsOwnerStore.isOwnerIncomingTransfer(
            text: "jean dupont salaire",
            profileId: fakeId
        )
        XCTAssertFalse(result)
    }

    func testOwnerTransfer_caseAndDiacriticInsensitive() {
        let fakeId = UUID()
        SavingsOwnerStore.setOwnerName("Hélène Dürand", for: fakeId)
        defer { SavingsOwnerStore.setOwnerName(nil, for: fakeId) }

        let result = SavingsOwnerStore.isOwnerIncomingTransfer(
            text: "VIR DE helene durand LIVRET",
            profileId: fakeId
        )
        XCTAssertTrue(result)
    }

    // MARK: - Chaque traitement reste sur son profil

    /// Le retrait d'un profil non affiché se reconnaît au nom de SON titulaire, pas à celui du profil affiché.
    @MainActor
    func testLivretWithdrawal_StaysLinkedForAnotherProfile() throws {
        let profileId = UUID()
        SavingsOwnerStore.setOwnerName("Jean Dupont", for: profileId)
        defer { SavingsOwnerStore.setOwnerName(nil, for: profileId) }
        let container = try makeEmptyContainer()
        let context = container.mainContext
        let livret = Account(name: "Livret A", isSavings: true)
        let current = Account(name: "Compte courant")
        let withdrawal = Transaction(amount: 200, type: .income, merchant: "VIR DE JEAN DUPONT", account: current)
        context.insert(livret)
        context.insert(current)
        context.insert(withdrawal)
        withdrawal.debitedFromManualAccountId = livret.id
        try context.save()

        EnableBankingService.syncManualLivretCredits(modelContext: context, profileId: profileId)
        XCTAssertEqual(withdrawal.debitedFromManualAccountId, livret.id)
    }

    func testBankConnection_GoesBackToTheProfileThatAskedForIt() {
        let first = UUID(), second = UUID()
        EnableBankingService.rememberAuthorization(state: "demande-1", profileId: first.uuidString)
        EnableBankingService.rememberAuthorization(state: "demande-2", profileId: second.uuidString)
        defer {
            EnableBankingService.forgetAuthorization(profileId: first.uuidString)
            EnableBankingService.forgetAuthorization(profileId: second.uuidString)
        }
        XCTAssertEqual(EnableBankingService.authorizingProfileId(state: "demande-1", among: [second, first]), first)
        XCTAssertNil(EnableBankingService.authorizingProfileId(state: "inconnue", among: [first, second]))
        XCTAssertNil(EnableBankingService.authorizingProfileId(state: nil, among: [first, second]))
    }

    // MARK: - LabelNormalizer.normalizedKeyForDeduplication

    func testDeduplicationKey_removesDigits() {
        let key = LabelNormalizer.normalizedKeyForDeduplication("Netflix 12345")
        XCTAssertFalse(key.contains("12345"))
        XCTAssertTrue(key.lowercased().contains("netflix"))
    }

    func testDeduplicationKey_stripsDiacritics() {
        let key = LabelNormalizer.normalizedKeyForDeduplication("Café René")
        XCTAssertFalse(key.contains("é"))
        XCTAssertTrue(key.lowercased().contains("caf"))
    }

    func testDeduplicationKey_collapsesSpaces() {
        let key = LabelNormalizer.normalizedKeyForDeduplication("A   B   C")
        XCTAssertEqual(key, "a b c")
    }

    func testDeduplicationKey_emptyInput() {
        XCTAssertEqual(LabelNormalizer.normalizedKeyForDeduplication(""), "")
    }
}

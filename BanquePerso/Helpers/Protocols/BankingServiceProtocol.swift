import Foundation
import SwiftData

// MARK: - Banking

/// Abstrait les opérations Enable Banking pour permettre l'injection de dépendances
/// et l'écriture de tests unitaires sans réseau ni SwiftData réels.
protocol BankingServiceProtocol {
    var hasSession: Bool { get }
    var isConfigured: Bool { get }

    /// Récupère le solde total depuis l'API (ou retourne 0 en cas d'erreur).
    func fetchTotalBalanceFromAPI(profileId: UUID?, forceRefresh: Bool) async -> Double

    /// Import incrémental des transactions depuis Enable Banking.
    @MainActor func refreshAndImportTransactions(
        modelContext: ModelContext,
        profileId: String
    ) async -> (imported: [ImportedTransactionSummary], skipped: Int, completeness: EnableBankingService.ImportCompleteness)

    /// Supprime les doublons créés pendant un sync (ex. PDNG Boursorama).
    @MainActor func removeGlobalDuplicateTransactions(modelContext: ModelContext, profileId: UUID?)

    /// Synchronise les crédits des livrets manuels (calcul depuis les transactions réelles).
    @MainActor func syncManualLivretCredits(modelContext: ModelContext, profileId: UUID?)

    /// Retourne le solde calculé pour un livret manuel (cumul des crédits).
    @MainActor func computedBalanceForManualLivret(account: Account, modelContext: ModelContext, profileId: UUID?) -> Double

    /// Nettoie les comptes EB orphelins (plus référencés dans la session active).
    @MainActor func cleanOrphanedEBAccounts(modelContext: ModelContext, profileId: String)
}

// MARK: - Investment

/// Abstrait les opérations Finary (portefeuille, comptes titres).
protocol InvestmentServiceProtocol {
    var hasToken: Bool { get }
    func refreshJWT() async -> Bool
    func fetchHoldingsAccounts() async -> Result<[FinaryHoldingAccount], FinaryAPIError>
    func fetchPortfolioSummary(period: String) async -> Result<FinaryAPIService.FinaryPortfolioSummary, FinaryAPIError>
}

// MARK: - Secure Storage

/// Abstrait le Keychain pour permettre de fakes en tests.
protocol SecureStorageProtocol {
    func save(_ data: Data, forKey key: String) -> Bool
    func load(forKey key: String) -> Data?
    func delete(forKey key: String) -> Bool
}

// MARK: - Transaction Classifier

/// Abstrait la classification automatique des transactions.
protocol TransactionClassifierProtocol {
    func suggestExpenseCategoryName(wording: String, rawWording: String?) -> String
    func suggestIncomeSource(label: String) -> IncomeSource?
}

// MARK: - Live implementations (production)

/// Adapte EnableBankingService (enum statique) au protocole.
struct LiveBankingService: BankingServiceProtocol {
    var hasSession: Bool { EnableBankingService.hasSession }
    var isConfigured: Bool { EnableBankingService.isConfigured }

    func fetchTotalBalanceFromAPI(profileId: UUID?, forceRefresh: Bool) async -> Double {
        await EnableBankingService.fetchTotalBalanceFromAPI(profileId: profileId, forceRefresh: forceRefresh)
    }

    @MainActor
    func refreshAndImportTransactions(
        modelContext: ModelContext,
        profileId: String
    ) async -> (imported: [ImportedTransactionSummary], skipped: Int, completeness: EnableBankingService.ImportCompleteness) {
        await EnableBankingService.refreshAndImportTransactions(modelContext: modelContext, profileId: profileId)
    }

    @MainActor
    func removeGlobalDuplicateTransactions(modelContext: ModelContext, profileId: UUID?) {
        // Après un import incrémental (14 jours) : inutile de relire tout l'historique.
        EnableBankingService.removeGlobalDuplicateTransactions(modelContext: modelContext, limit: 1_800, profileId: profileId?.uuidString)
    }

    @MainActor
    func syncManualLivretCredits(modelContext: ModelContext, profileId: UUID?) {
        EnableBankingService.syncManualLivretCredits(modelContext: modelContext, profileId: profileId)
    }

    @MainActor
    func computedBalanceForManualLivret(account: Account, modelContext: ModelContext, profileId: UUID?) -> Double {
        EnableBankingService.computedBalanceForManualLivret(account: account, modelContext: modelContext, profileId: profileId)
    }

    @MainActor
    func cleanOrphanedEBAccounts(modelContext: ModelContext, profileId: String) {
        EnableBankingService.cleanOrphanedEBAccounts(modelContext: modelContext, profileId: profileId)
    }
}

/// Adapte FinaryAPIService (enum statique) au protocole.
struct LiveInvestmentService: InvestmentServiceProtocol {
    var hasToken: Bool { FinaryAPIService.hasStoredToken }

    func refreshJWT() async -> Bool {
        await FinaryAPIService.refreshJWT()
    }

    func fetchHoldingsAccounts() async -> Result<[FinaryHoldingAccount], FinaryAPIError> {
        await FinaryAPIService.fetchHoldingsAccounts()
    }

    func fetchPortfolioSummary(period: String) async -> Result<FinaryAPIService.FinaryPortfolioSummary, FinaryAPIError> {
        await FinaryAPIService.fetchPortfolioSummary(period: period)
    }
}

/// Adapte KeychainHelper au protocole SecureStorageProtocol.
struct LiveSecureStorage: SecureStorageProtocol {
    private let service = "com.perso.BanquePerso.secureStorage"

    func save(_ data: Data, forKey key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String:   data
        ]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    func load(forKey key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String:  true,
            kSecMatchLimit as String:  kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func delete(forKey key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Adapte FinaryAPIService (classification) au protocole.
struct LiveTransactionClassifier: TransactionClassifierProtocol {
    func suggestExpenseCategoryName(wording: String, rawWording: String?) -> String {
        FinaryAPIService.suggestExpenseCategoryName(wording: wording, rawWording: rawWording)
    }

    func suggestIncomeSource(label: String) -> IncomeSource? {
        FinaryAPIService.suggestIncomeSource(label: label)
    }
}

// MARK: - ServiceContainer (point d'injection central)

/// Conteneur DI passé via `.environmentObject(ServiceContainer.shared)`.
/// En production, toutes les propriétés sont les implémentations `Live*`.
/// En test, remplacez par des mocks : `ServiceContainer(banking: MockBankingService())`.
final class ServiceContainer: ObservableObject {
    let banking: BankingServiceProtocol
    let investment: InvestmentServiceProtocol
    let secureStorage: SecureStorageProtocol
    let classifier: TransactionClassifierProtocol

    init(
        banking: BankingServiceProtocol = LiveBankingService(),
        investment: InvestmentServiceProtocol = LiveInvestmentService(),
        secureStorage: SecureStorageProtocol = LiveSecureStorage(),
        classifier: TransactionClassifierProtocol = LiveTransactionClassifier()
    ) {
        self.banking = banking
        self.investment = investment
        self.secureStorage = secureStorage
        self.classifier = classifier
    }

    static let shared = ServiceContainer()
}

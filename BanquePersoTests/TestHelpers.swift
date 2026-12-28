import XCTest
import SwiftData
@testable import BanquePerso

// MARK: - Container helpers

/// Crée un ModelContainer vide in-memory avec le schéma complet de l'app.
@MainActor
func makeEmptyContainer() throws -> ModelContainer {
    try ModelContainer(
        for: Transaction.self, TransactionSplit.self, BanquePerso.Category.self, Account.self,
            FinaryAccount.self, AutoCategorizationRule.self,
            PortfolioSnapshot.self, EpargneSnapshot.self,
            ManualInvestmentAccount.self, ManualInvestmentPosition.self, SavingsGoal.self,
            ProjetLigneBudget.self, ProjetMouvementEpargne.self, ProjetReglages.self, ProjetTache.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
}

/// Crée un ModelContainer in-memory peuplé depuis le jeu de données inventé.
/// Utilise #file pour résoudre le chemin relatif — pas besoin de Bundle resource.
@MainActor
func makeContainerFromFixture() throws -> ModelContainer {
    let fixtureURL = URL(fileURLWithPath: #file)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/donnees_inventees.json")
    let data = try Data(contentsOf: fixtureURL)

    // Décoder le backup v2 (multi-profils)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let full = try decoder.decode(BackupService.FullAppBackup.self, from: data)
    guard let firstStore = full.profileStores.first else {
        throw CocoaError(.fileReadUnknown)
    }

    // Ré-encoder le store en JSON v1 pour BackupService.importJSON
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let v1Data = try encoder.encode(firstStore.store)

    let container = try makeEmptyContainer()
    _ = BackupService.importJSON(data: v1Data, context: container.mainContext)
    return container
}

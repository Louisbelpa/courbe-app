import SwiftData
import Foundation

// MARK: - SwiftData Versioned Schema
// Permet des migrations structurées au lieu de supprimer la base de données.

enum BanquePersoSchemaV1: VersionedSchema {
    static var versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            Transaction.self,
            Category.self,
            Account.self,
            FinaryAccount.self,
            AutoCategorizationRule.self,
            PortfolioSnapshot.self,
            EpargneSnapshot.self,
            ManualInvestmentAccount.self,
            ManualInvestmentPosition.self,
            SavingsGoal.self,
            ProjetLigneBudget.self,
            ProjetMouvementEpargne.self,
            ProjetReglages.self,
            ProjetTache.self,
        ]
    }
}

enum BanquePersoSchemaV2: VersionedSchema {
    static var versionIdentifier = Schema.Version(2, 0, 0)

    static var models: [any PersistentModel.Type] {
        [
            Transaction.self,
            TransactionSplit.self,
            Category.self,
            Account.self,
            FinaryAccount.self,
            AutoCategorizationRule.self,
            PortfolioSnapshot.self,
            EpargneSnapshot.self,
            ManualInvestmentAccount.self,
            ManualInvestmentPosition.self,
            SavingsGoal.self,
            ProjetLigneBudget.self,
            ProjetMouvementEpargne.self,
            ProjetReglages.self,
            ProjetTache.self,
        ]
    }
}

// MARK: - Migration Plan

enum BanquePersoMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [BanquePersoSchemaV1.self, BanquePersoSchemaV2.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: BanquePersoSchemaV1.self, toVersion: BanquePersoSchemaV2.self)
        ]
    }
}

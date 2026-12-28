import SwiftData

/// Toutes les données enregistrées par l'app : seule liste à compléter pour un nouveau `@Model`.
/// Un modèle oublié ici fait effacer ses données par SwiftData à l'ouverture de la base.
enum BanquePersoModels {
    static var all: [any PersistentModel.Type] {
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

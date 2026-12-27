import SwiftUI

/// Données mensuelles pour les statistiques et le bilan annuel.
struct MonthlyData: Identifiable, Sendable {
    var id: Date { month }
    let month: Date
    let label: String
    let income: Double
    let expenses: Double
    /// Revenus de la catégorie « salaire » uniquement (base objectif d'épargne alignée sur l'accueil).
    var baseIncome: Double = 0
    /// Solde des livrets en fin de mois (nil si pas de comptes épargne).
    var livretEndOfMonth: Double? = nil
    /// Épargne totale réalisée sur cette période (basée sur les catégories épargne/livret/pea).
    var savings: Double = 0
}

/// Snapshot léger d'une transaction pour les graphiques (évite de garder les objets SwiftData en mémoire).
struct ChartTransactionSnapshot: Sendable {
    let date: Date
    let amount: Double
    let type: TransactionType
    let isHidden: Bool
    /// True si la transaction provient d'un compte d'épargne (Livret A, etc.) — ces revenus ne comptent pas dans les totaux.
    let accountIsSavings: Bool
    var accountIsHidden = false
    let categoryName: String?
    let categoryColorHex: String?
    let categoryIcon: String?
    /// Raw value de IncomeSource (salary, refund, etc.) pour aligner le taux d’épargne sur salaire + remboursements.
    let incomeSourceRaw: String?
    /// True s’il s’agit d’un retrait d’épargne vers le compte courant (retrait manuel ou virement titulaire configuré).
    let isSavingsWithdrawal: Bool
    /// True si cette transaction doit être comptée dans les totaux « revenus ».
    let countsAsIncomeInTotals: Bool
    /// Ventilation éventuelle d'une dépense multi-catégories.
    let splitCategoryAmounts: [(name: String, colorHex: String, icon: String, amount: Double)]
}

/// Représentation légère d'une catégorie pour l'affichage dans les graphiques.
struct CategoryDisplay: Identifiable {
    var id: String { "\(name)-\(icon)" }
    let name: String
    let color: Color
    let icon: String
}

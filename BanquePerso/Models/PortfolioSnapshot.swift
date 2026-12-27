import Foundation
import SwiftData

/// Instantané quotidien de la valorisation totale du portefeuille.
/// Permet de calculer les évolutions 1m/3m/1a en local, sans dépendre de l'API Finary.
@Model
final class PortfolioSnapshot {
    /// Date de capture (normalisée à minuit pour faciliter la dédup journalière).
    var date: Date
    /// Valorisation Finary (comptes d'investissement visibles).
    var finaryTotal: Double
    /// Réservé (compatibilité schéma).
    var powensTotal: Double

    init(date: Date = .now, finaryTotal: Double, powensTotal: Double = 0) {
        // Normalise à minuit (heure locale) pour la dédup journalière
        self.date        = Calendar.current.startOfDay(for: date)
        self.finaryTotal = finaryTotal
        self.powensTotal = powensTotal
    }

    var total: Double { finaryTotal + powensTotal }
}

import Foundation
import SwiftData

/// Instantané quotidien de l'épargne globale (livrets + Finary).
/// Utilisé pour le graphique « Mon épargne » (évolution dans le temps).
@Model
final class EpargneSnapshot {
    /// Date de capture (minuit, un seul point par jour).
    var date: Date
    /// Total épargne = livrets (showInEpargneSection) + comptes Finary investissement.
    var total: Double

    init(date: Date = .now, total: Double) {
        self.date = Calendar.current.startOfDay(for: date)
        self.total = total
    }
}

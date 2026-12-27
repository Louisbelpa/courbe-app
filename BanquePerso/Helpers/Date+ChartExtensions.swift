import SwiftUI
import Charts

// MARK: - Date helpers pour graphiques

extension Date {
    /// Crée une date à partir de composants (tests, axes, calculs).
    static func from(year: Int, month: Int, day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }
}

// MARK: - Constantes de style pour graphiques

enum ChartStyle {
    /// Grille horizontale/verticale en pointillés pour les axes.
    static let gridStroke = StrokeStyle(lineWidth: 0.5, dash: [2, 4])
    static let gridOpacity: Double = 0.3
    /// Épaisseur de la courbe type ligne d’évolution.
    static let lineWidth: CGFloat = 3
}

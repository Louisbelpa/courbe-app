import Foundation
import SwiftData
import SwiftUI

/// Point 7 — Objectif d'épargne par enveloppe.
/// Permet de définir plusieurs objectifs (vacances, urgence, etc.)
/// avec un montant cible et un suivi de la progression.
@Model
final class SavingsGoal {
    var id: UUID
    var name: String
    var targetAmount: Double
    var currentAmount: Double
    var icon: String
    var colorHex: String
    var deadline: Date?
    var createdAt: Date
    var isCompleted: Bool

    init(
        id: UUID = UUID(),
        name: String,
        targetAmount: Double,
        currentAmount: Double = 0,
        icon: String = "target",
        colorHex: String = "#2D6A4F",
        deadline: Date? = nil,
        createdAt: Date = .now,
        isCompleted: Bool = false
    ) {
        self.id = id
        self.name = name
        self.targetAmount = targetAmount
        self.currentAmount = currentAmount
        self.icon = icon
        self.colorHex = colorHex
        self.deadline = deadline
        self.createdAt = createdAt
        self.isCompleted = isCompleted
    }

    // MARK: - Computed

    var progress: Double {
        guard targetAmount > 0 else { return 0 }
        return min(currentAmount / targetAmount, 1.0)
    }

    var remaining: Double {
        max(targetAmount - currentAmount, 0)
    }

    var color: Color {
        Color(hex: colorHex) ?? .green
    }

    /// Montant mensuel nécessaire pour atteindre l'objectif avant la deadline.
    var monthlyNeeded: Double? {
        guard let deadline = deadline else { return nil }
        let months = Calendar.current.dateComponents([.month], from: .now, to: deadline).month ?? 0
        guard months > 0 else { return nil }
        return remaining / Double(months)
    }

    // MARK: - Icônes et couleurs prédéfinies

    static let availableIcons: [String] = [
        "target", "airplane", "car.fill", "house.fill", "gift.fill",
        "cross.case.fill", "graduationcap.fill", "heart.fill",
        "banknote.fill", "shield.fill", "star.fill", "sparkles"
    ]

    static let availableColors: [String] = [
        "#2D6A4F", "#10B981", "#3B82F6", "#8B5CF6",
        "#F59E0B", "#EF4444", "#EC4899", "#06B6D4"
    ]
}

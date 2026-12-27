import UIKit

/// Point 15 — Retour haptique sur les actions clés.
/// Centralise tous les retours haptiques de l'app pour cohérence.
enum HapticService {

    // MARK: - Feedback generators (lazy, réutilisés)

    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    // MARK: - Actions sémantiques

    /// Transaction ajoutée/modifiée avec succès.
    static func transactionSaved() {
        notificationGenerator.notificationOccurred(.success)
    }

    /// Sync/refresh terminé avec succès.
    static func syncCompleted() {
        notificationGenerator.notificationOccurred(.success)
    }

    /// Budget dépassé ou alerte.
    static func budgetAlert() {
        notificationGenerator.notificationOccurred(.warning)
    }

    /// Erreur (import échoué, sync échouée, etc.).
    static func error() {
        notificationGenerator.notificationOccurred(.error)
    }

    /// Sélection d'un élément (onglet, période, catégorie).
    static func selection() {
        selectionGenerator.selectionChanged()
    }

    /// Tap léger (bouton secondaire, toggle).
    static func lightTap() {
        lightGenerator.impactOccurred()
    }

    /// Tap moyen (action principale, validation).
    static func mediumTap() {
        mediumGenerator.impactOccurred()
    }

    /// Tap fort (suppression, action destructive).
    static func heavyTap() {
        heavyGenerator.impactOccurred()
    }

    /// Prépare les générateurs (à appeler en onAppear des vues principales).
    static func prepare() {
        lightGenerator.prepare()
        mediumGenerator.prepare()
        selectionGenerator.prepare()
        notificationGenerator.prepare()
    }
}

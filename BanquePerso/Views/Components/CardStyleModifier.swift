import SwiftUI

private struct AppCardModifier: ViewModifier {
    @Environment(\.dashboardAccentTheme) private var dashboardAccentTheme

    func body(content: Content) -> some View {
        let cardBg = dashboardAccentTheme?.cardBackground ?? AppDesign.cardBackground
        content
            .background(cardBg)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .cardShadow()
    }
}

extension View {
    /// Conteneur carte standard — identique à AppSectionCard mais sans padding intégré.
    /// Respecte `dashboardAccentTheme` sur l’accueil multi-profils si défini.
    func appCard() -> some View {
        self.modifier(AppCardModifier())
    }
}

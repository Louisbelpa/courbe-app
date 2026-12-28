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

// MARK: - Accordéon

/// Contenu d'un accordéon : la carte s'ouvre et se referme dessus, sans qu'il glisse sous le titre.
/// À placer juste après le titre, toujours présent (pas dans un `if`), marges du contenu comprises.
struct FoldReveal<Content: View>: View {
    let isOpen: Bool
    @ViewBuilder let content: () -> Content

    /// Construit à la première ouverture, puis gardé : retiré en pleine animation, il traverserait le titre.
    @State private var wasOpened = false

    var body: some View {
        FoldLayout(progress: isOpen ? 1 : 0) {
            if isOpen || wasOpened { content() }
        }
        .clipShape(FoldClip())
        .opacity(isOpen ? 1 : 0)
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
        .onChange(of: isOpen, initial: true) { _, isOpen in
            if isOpen { wasOpened = true }
        }
    }
}

/// Garde le contenu à sa taille et à sa place ; seule la hauteur visible change.
private struct FoldLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let height = sizes.reduce(0) { $0 + $1.height }
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: height * max(0, progress))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for subview in subviews {
            let size = ProposedViewSize(width: bounds.width, height: nil)
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: size)
            y += subview.sizeThatFits(size).height
        }
    }
}

/// Ne coupe qu'en hauteur : un contenu peut dépasser un peu sur les côtés.
private struct FoldClip: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -24, dy: 0)) }
}

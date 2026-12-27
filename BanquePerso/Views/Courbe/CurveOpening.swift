import SwiftUI

/// Ouverture de l'app : la pièce du logo se remplit, s'agrandit, puis laisse voir l'accueil, déjà chargé dessous.
/// Seulement au vrai démarrage ; attend le déverrouillage s'il y en a un.
struct CurveOpening: View {
    let theme: AccentTheme
    /// App au premier plan et déverrouillée.
    let isReady: Bool
    let onEnd: () -> Void

    @State private var isFilled = false
    @State private var isOpen = false
    @State private var isGone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let size: CGFloat = 198

    var body: some View {
        ZStack {
            theme.accentFill
            Circle()
                .fill(Self.cream.opacity(0.26))
                .frame(width: Self.size, height: Self.size)
                .scaleEffect(isOpen ? 3 : 1)
                .opacity(isOpen ? 0 : 1)
            ZStack {
                CoinWave().fill(Self.cream)
                // La pièce prend la couleur de la page en s'ouvrant.
                CoinWave().fill(CurvePalette.background).opacity(isOpen ? 1 : 0)
            }
            .frame(width: Self.size, height: Self.size)
            .offset(y: isFilled ? 0 : Self.size)
            .scaleEffect(isOpen ? 2.6 : 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .mask { Circle().frame(width: Self.size, height: Self.size).scaleEffect(isOpen ? 12 : 1) }
        }
        .ignoresSafeArea()
        .opacity(isGone ? 0 : 1)
        .allowsHitTesting(!isOpen)
        .accessibilityHidden(true)
        .task(id: isReady) { await play() }
    }

    private static let cream = Color(hex: "#F7F1E6") ?? .white

    private func play() async {
        guard isReady else { return }
        if reduceMotion {
            isFilled = true
        } else {
            withAnimation(.easeOut(duration: 0.4)) { isFilled = true }
            guard await pause(420) else { return }
            #if DEBUG
            // Captures d'écran automatiques : rester sur la pièce.
            if UserDefaults.standard.bool(forKey: "courbeOuverture") { return }
            #endif
            withAnimation(.easeIn(duration: 0.32)) { isOpen = true }
        }
        guard await pause(260) else { return }
        withAnimation(.easeOut(duration: 0.22)) { isGone = true }
        guard await pause(230) else { return }
        onEnd()
    }

    /// `false` si l'app vient d'être verrouillée ou quittée : tout reprendra au retour.
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }
}

/// Partie remplie de la pièce : même courbe que le logo (`scripts/logo/generer.js`), prolongée sur les côtés et vers le bas.
private struct CoinWave: Shape {
    func path(in rect: CGRect) -> Path {
        // Dans le logo, la pièce va de 182 à 842 sur les deux axes.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 182) / 660 * rect.width, y: rect.minY + (y - 182) / 660 * rect.height)
        }
        var path = Path()
        path.move(to: point(-3_000, 405.3))
        path.addLine(to: point(199.7, 405.3))
        path.addCurve(to: point(542, 645), control1: point(339.6, 450.4), control2: point(397, 645))
        path.addCurve(to: point(835.6, 447.3), control1: point(677, 645), control2: point(719.1, 489.2))
        path.addLine(to: point(4_000, 447.3))
        path.addLine(to: point(4_000, 5_000))
        path.addLine(to: point(-3_000, 5_000))
        path.closeSubpath()
        return path
    }
}

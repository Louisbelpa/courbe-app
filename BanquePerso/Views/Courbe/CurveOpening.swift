import SwiftUI

/// Courbe de l'accueil telle qu'elle est posée à l'écran : l'ouverture s'y raccorde exactement.
@MainActor
final class CurveLanding {
    static let shared = CurveLanding()

    struct Curve {
        let heights: [Double]
        let top: CGFloat
        let bottom: CGFloat
        let fill: Color
        /// `false` tant que l'accueil n'a pas ses montants.
        let isLoaded: Bool
    }

    /// Seulement pendant l'ouverture.
    var isNeeded = CurveDesign.isActive
    var curve: Curve?
}

/// Ouverture de l'app : la pièce du logo, déjà remplie, s'étire jusqu'à devenir la courbe de l'accueil.
/// L'écran de lancement d'iOS montre la même pièce au même endroit (`LaunchCoin`), pour qu'elle ne bouge pas entre les deux.
/// Seulement au vrai démarrage ; attend le déverrouillage s'il y en a un.
struct CurveOpening: View {
    let theme: AccentTheme
    /// App au premier plan et déverrouillée.
    let isReady: Bool
    let onEnd: () -> Void

    @State private var landing: CurveLanding.Curve?
    @State private var progress: CGFloat = 0
    /// Petit élan : la pièce se resserre avant de s'ouvrir.
    @State private var isGathered = false
    @State private var isGone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            theme.accentFill
            // Accueil en jaune ou en rouge : la couleur change pendant que la pièce s'étire.
            if let landing { landing.fill.opacity(progress) }
            ZStack {
                CoinMorph(progress: progress, landing: nil)
                    .fill(Self.cream.opacity(0.26 * max(0, 1 - 1.6 * progress)))
                CoinMorph(progress: progress, landing: landing ?? Self.fallback)
                    .fill(Self.cream)
                CoinMorph(progress: progress, landing: landing ?? Self.fallback)
                    .fill(CurvePalette.background)
                    .opacity(progress)
            }
            .scaleEffect(isGathered ? 0.88 : 1)
        }
        .ignoresSafeArea()
        .opacity(isGone ? 0 : 1)
        .allowsHitTesting(!isGone)
        .accessibilityHidden(true)
        .task(id: isReady) { await play() }
    }

    private static let cream = Color(hex: "#F7F1E6") ?? .white
    /// Accueil pas encore prêt ou autre écran affiché.
    private static let fallback = CurveLanding.Curve(heights: [0.5, 0.5], top: 260, bottom: 440, fill: .clear, isLoaded: false)

    private func play() async {
        guard isReady else { return }
        // Le temps de voir la pièce, et que l'accueil ait ses montants (il continue de charger sinon).
        guard await pause(180) else { return }
        for _ in 0..<12 where CurveLanding.shared.curve?.isLoaded != true {
            guard await pause(40) else { return }
        }
        #if DEBUG
        // Captures d'écran automatiques : rester sur la pièce.
        if UserDefaults.standard.bool(forKey: "courbeOuverture") { return }
        #endif
        landing = CurveLanding.shared.curve
        #if DEBUG
        // Ou la figer en cours de route (de 0 à 1).
        let step = UserDefaults.standard.double(forKey: "courbeOuvertureEtape")
        if step > 0 { progress = step; return }
        #endif
        if !reduceMotion {
            withAnimation(.easeInOut(duration: 0.26)) { isGathered = true }
            guard await pause(250) else { return }
            // L'élan se relâche avant que la page touche les bords, sinon un liseré y resterait visible.
            withAnimation(.easeInOut(duration: 0.38)) { isGathered = false }
            withAnimation(.timingCurve(0.6, 0, 0.18, 1, duration: 1)) { progress = 1 }
            guard await pause(800) else { return }
        }
        // Les deux courbes sont l'une sur l'autre : seuls les montants et les cartes semblent apparaître.
        withAnimation(.easeInOut(duration: 0.45)) { isGone = true }
        guard await pause(460) else { return }
        CurveLanding.shared.isNeeded = false
        onEnd()
    }

    /// `false` si l'app vient d'être verrouillée ou quittée : tout reprendra au retour.
    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }
}

/// De la pièce (0) à la page sous la courbe (1). Sans courbe : la pièce entière.
private struct CoinMorph: Shape {
    var progress: CGFloat
    let landing: CurveLanding.Curve?

    /// Diamètre de la pièce ; le même que l'image de l'écran de lancement.
    private static let size: CGFloat = 132

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
        let half = Self.size / 2
        // Les bords de l'écran sont atteints un peu avant la fin : pas de liseré pendant que la courbe se pose.
        let spread = min(1, progress * 1.25)
        let left = rect.midX - half + (rect.minX - rect.midX + half) * spread
        let right = rect.midX + half + (rect.maxX - rect.midX - half) * spread
        let bottom = rect.midY + half + (rect.maxY - rect.midY - half) * spread
        let top = mix(rect.midY - half, landing?.top ?? rect.minY)
        // Garde une forme ronde le plus longtemps possible.
        let corner = min(right - left, bottom - top) / 2 * (1 - spread)
        let outline = Path(
            roundedRect: CGRect(x: left, y: top, width: right - left, height: max(0, bottom - top)),
            cornerRadius: corner
        )
        guard let landing else { return outline }

        let last = Self.wave.count - 1
        var filled = Path()
        filled.move(to: CGPoint(x: left, y: bottom))
        for index in 0...last {
            let fraction = Double(index) / Double(last)
            let coin = rect.midY - half + CGFloat(Self.wave[index]) * Self.size
            let page = landing.bottom - CGFloat(CurveSampler.value(landing.heights, at: fraction)) * (landing.bottom - landing.top)
            filled.addLine(to: CGPoint(x: left + CGFloat(fraction) * (right - left), y: mix(coin, page)))
        }
        filled.addLine(to: CGPoint(x: right, y: bottom))
        filled.closeSubpath()
        // Page atteinte : plus rien à arrondir, et la courbe peut dépasser (salaire).
        return progress >= 1 ? filled : filled.intersection(outline)
    }

    /// Courbe du logo (`scripts/logo/generer.js`), de gauche à droite : distance au haut de la pièce, sur son diamètre.
    private static let wave: [Double] = {
        // Deux courbes de Bézier dans un repère où la pièce va de 182 à 842.
        let curves: [[(Double, Double)]] = [
            [(199.7, 405.3), (339.6, 450.4), (397, 645), (542, 645)],
            [(542, 645), (677, 645), (719.1, 489.2), (835.6, 447.3)]
        ]
        let points = curves.flatMap { curve in
            (0...60).map { step -> (x: Double, y: Double) in
                let t = Double(step) / 60, u = 1 - t
                let weights = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
                return (
                    zip(weights, curve).reduce(0) { $0 + $1.0 * $1.1.0 },
                    zip(weights, curve).reduce(0) { $0 + $1.0 * $1.1.1 }
                )
            }
        }
        return (0...CurveSampler.count).map { index in
            let x = 182 + 660 * Double(index) / Double(CurveSampler.count)
            guard let next = points.firstIndex(where: { $0.x >= x }) else { return (447.3 - 182) / 660 }
            guard next > 0 else { return (405.3 - 182) / 660 }
            let a = points[next - 1], b = points[next]
            let part = b.x > a.x ? (x - a.x) / (b.x - a.x) : 0
            return (a.y + (b.y - a.y) * part - 182) / 660
        }
    }()
}

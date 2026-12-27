import SwiftUI

/// Page ouverte depuis un écran en courbe (opérations, détail d'une charge) : même en-tête coloré découpé par une
/// courbe, avec le bouton retour habituel. L'en-tête défile avec la liste.
struct CurvePage<Content: View>: View {
    let title: String
    let tone: CurveTone
    let reading: CurveReading
    /// Valeurs qui dessinent le bas de l'en-tête.
    let values: [Double]
    var isSoftened = false
    let isMasked: Bool
    @ViewBuilder let content: () -> Content

    @State private var owner = UUID()
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 50
    @Environment(CurveChrome.self) private var chrome: CurveChrome?
    @Environment(\.curveTab) private var tab

    private static var curveHeight: CGFloat { 60 }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                VStack(spacing: CurvePalette.cardSpacing) { content() }
                    .padding(.horizontal, CurvePalette.cardMargin)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .background(CurvePalette.background.ignoresSafeArea())
        // Garde la couleur derrière la barre de navigation pendant le défilement.
        .overlay(alignment: .top) {
            Color.clear.frame(height: 0).background(tone.fill, ignoresSafeAreaEdges: .top)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbarColorScheme(tone.isDark ? .dark : .light, for: .navigationBar)
        .background { if tone.isDark { CurveBarAppearance().frame(width: 0, height: 0).accessibilityHidden(true) } }
        .onAppear { if let tab { chrome?.show(tab, owner: owner, tone: tone) } }
        .onDisappear { if let tab { chrome?.hide(tab, owner: owner) } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(reading.label)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(reading.value)
                    .font(.system(size: min(numberSize, 72), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .blur(radius: isMasked && reading.isAmount ? 16 : 0)
                CurveFigures(figures: reading.figures, tone: tone, isMasked: isMasked)
            }
            .foregroundStyle(tone.text)
            .padding(.horizontal, CurvePalette.margin)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Déborde vers le haut : pas de blanc quand on tire la page.
            .background {
                ZStack {
                    tone.fill.padding(.top, -900)
                    tone.pageGradient
                }
                .padding(.bottom, -1)
            }
            CurveFill(heights: CurveVector(heights), top: 10, bottom: Self.curveHeight - 14)
                .fill(tone.deep)
                .frame(height: Self.curveHeight)
                .accessibilityHidden(true)
        }
    }

    private var heights: [Double] {
        let samples = CurveSampler.samples(values, softened: isSoftened)
        let low = samples.min() ?? 0
        let span = (samples.max() ?? 0) - low
        // Montant toujours identique : bord droit tout en bas, sans vide au-dessus du contenu.
        return samples.map { span > 0.005 ? ($0 - low) / span : 0 }
    }
}

private struct CurveTabKey: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    /// Écran principal qui contient cette page.
    var curveTab: Int? {
        get { self[CurveTabKey.self] }
        set { self[CurveTabKey.self] = newValue }
    }
}

extension View {
    /// Ouvre une page toute seule pour les captures d'écran automatiques (`-courbeDetail YES`).
    @ViewBuilder
    func openForScreenshots(_ action: @escaping () -> Void) -> some View {
        #if DEBUG
        task {
            guard UserDefaults.standard.bool(forKey: "courbeDetail") else { return }
            try? await Task.sleep(for: .seconds(4))
            action()
        }
        #else
        self
        #endif
    }
}

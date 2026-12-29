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
    /// Vraie courbe à parcourir au doigt, à la place du simple dessin en bas de l'en-tête.
    var trace: CurveTrace?
    var onSelect: (Int) -> Void = { _ in }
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
        .modifier(CurveBackButton())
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
                    .font(CurveFont.hero(min(numberSize, 80)))
                    .kerning(CurveFont.heroSpacing * min(numberSize, 80))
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
                tone.fill
                    .padding(.top, -900)
                    .padding(.bottom, -1)
            }
            if let trace {
                CurvePageChart(trace: trace, tone: tone, onSelect: onSelect)
                    .accessibilityElement()
                    .accessibilityLabel(reading.label)
                    .accessibilityValue(isMasked && reading.isAmount ? "Montant masqué" : reading.value)
                    .accessibilityAdjustableAction { direction in
                        let last = trace.values.count - 1
                        onSelect(min(last, max(0, (trace.selected ?? last) + (direction == .increment ? 1 : -1))))
                    }
            } else {
                CurveFill(heights: CurveVector(heights), top: 10, bottom: Self.curveHeight - 14)
                    .fill(tone.fill)
                    .frame(height: Self.curveHeight)
                    .accessibilityHidden(true)
            }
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

/// Courbe d'une page, avec les mêmes repères et le même geste que celle des écrans principaux.
private struct CurvePageChart: View {
    let trace: CurveTrace
    let tone: CurveTone
    let onSelect: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottom: CGFloat = 160

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let width = geo.size.width
                let geometry = CurveGeometry(trace: trace, top: 14, bottom: Self.bottom)
                ZStack(alignment: .topLeading) {
                    CurveHatch()
                        .stroke(tone.fill.opacity(colorScheme == .dark ? 0.7 : 0.38), lineWidth: 1.8)
                        .frame(width: width, height: geometry.bottom - geometry.top + 26)
                        .clipped()
                        .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                        .offset(y: geometry.top)
                    CurveFill(heights: CurveVector(geometry.heights), top: geometry.top, bottom: geometry.bottom)
                        .fill(tone.fill)
                        .animation(reduceMotion ? nil : AppMotion.easeMedium, value: trace.values)
                    if let selected = trace.selected, trace.values.indices.contains(selected) {
                        Circle()
                            .fill(tone.dot)
                            .stroke(CurvePalette.background, lineWidth: 6)
                            .frame(width: 26, height: 26)
                            .position(geometry.point(selected, width: width))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { scrub($0.x, width: width, isDragging: false) }
                .gesture(CurveScrubGesture {
                    scrub($0, width: width, isDragging: true)
                } onEnd: { start, end, velocity in
                    guard let home = trace.home, CurveScrub.stops(
                        on: home, from: start, to: end, velocity: velocity, width: width, count: trace.values.count
                    ) else { return }
                    withAnimation(reduceMotion ? nil : AppMotion.easeShort) { select(home) }
                })
            }
            .frame(height: Self.bottom + 10)
            .padding(.bottom, 4)
            HStack {
                ForEach(trace.axis, id: \.index) { label in
                    if label.index > 0 { Spacer(minLength: 8) }
                    Text(label.text)
                }
            }
            .font(.footnote)
            .foregroundStyle(CurvePalette.dim)
            .padding(.horizontal, CurvePalette.margin)
            .padding(.bottom, 6)
        }
    }

    private func scrub(_ x: CGFloat, width: CGFloat, isDragging: Bool) {
        guard trace.values.count > 1, width > 0 else { return }
        select(CurveScrub.index(
            at: x, width: width, count: trace.values.count, home: trace.home,
            isHeld: isDragging && trace.selected == trace.home
        ))
    }

    private func select(_ index: Int) {
        guard index != trace.selected else { return }
        if index == trace.home { HapticService.lightTap() } else { HapticService.selection() }
        onSelect(index)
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

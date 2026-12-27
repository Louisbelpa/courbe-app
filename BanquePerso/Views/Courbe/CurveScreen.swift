import SwiftUI
import UIKit

// Affichage en courbe : la zone colorée du haut est découpée par une courbe (solde, charges, mois, patrimoine).
// On la parcourt du doigt ; quand on fait défiler la liste, elle se réduit.

// MARK: - Couleurs

enum CurvePalette {
    static let background = ThemePalette.adaptive(light: 0xF0F2F1, dark: 0x0D0F0E)
    static let card = ThemePalette.adaptive(light: 0xFFFFFF, dark: 0x1A1D1C)
    /// Fond d'une barre, d'un champ ou d'un bouton, dans une carte.
    static let soft = ThemePalette.adaptive(light: 0xEBEEEC, dark: 0x282C2A)
    static let ink = ThemePalette.adaptive(light: 0x17181C, dark: 0xF3F3F5)
    static let dim = ThemePalette.adaptive(light: 0x62656E, dark: 0xA3A6B0)
    static let plus = ThemePalette.adaptive(light: 0x1F6B4F, dark: 0x74CFA6)
    static let warning = ThemePalette.adaptive(light: 0xF2B544, dark: 0xF2B544)
    static let onWarning = ThemePalette.adaptive(light: 0x2A1D05, dark: 0x2A1D05)
    static let problem = ThemePalette.adaptive(light: 0xB23A2E, dark: 0xF08D80)
    /// Marge des textes de l'en-tête coloré.
    static let margin: CGFloat = 22
    /// Marge des cartes.
    static let cardMargin: CGFloat = 16
    static let cardSpacing: CGFloat = 12
}

struct CurveTone: Equatable {
    /// Deux couleurs adaptatives créées séparément ne sont jamais égales : comparer les noms,
    /// sinon chaque affichage en déclenche un autre, sans fin.
    let name: String
    let fill: Color
    var text: Color = .white
    var isDark = true

    static func == (lhs: CurveTone, rhs: CurveTone) -> Bool { lhs.name == rhs.name }

    /// Bas du dégradé. Le jaune reste clair : son texte est foncé.
    /// En sombre, moins noir qu'en clair : la zone colorée doit se détacher du fond.
    var deep: Color {
        let base = UIColor(fill)
        let isDark = isDark
        return Color(UIColor { traits in
            let shade: CGFloat = isDark ? (traits.userInterfaceStyle == .dark ? 0.3 : 0.6) : 0.1
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            base.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            return UIColor(red: red * (1 - shade), green: green * (1 - shade), blue: blue * (1 - shade), alpha: alpha)
        })
    }

    /// Trait de la courbe sur fond noir.
    var line: Color { fill.mix(with: .white, by: 0.5) }

    /// - Parameter end: hauteur où le dégradé se termine, de 0 à 1.
    func gradient(to end: CGFloat) -> LinearGradient {
        LinearGradient(colors: [fill, deep], startPoint: UnitPoint(x: 0.5 - 0.43 * end, y: 0), endPoint: UnitPoint(x: 0.5 + 0.43 * end, y: end))
    }

    /// En-tête d'une page : de haut en bas, pour rejoindre la vague dessinée dessous.
    var pageGradient: LinearGradient { LinearGradient(colors: [fill, deep], startPoint: .top, endPoint: .bottom) }

    static func month(_ theme: AccentTheme) -> CurveTone { CurveTone(name: "mois-\(theme.rawValue)", fill: theme.accentFill) }
    static let tight = CurveTone(name: "serre", fill: CurvePalette.warning, text: CurvePalette.onWarning, isDark: false)
    static let overdraft = CurveTone(name: "decouvert", fill: ThemePalette.adaptive(light: 0xB23A2E, dark: 0xB23A2E))
    static let charges = CurveTone(name: "charges", fill: ThemePalette.adaptive(light: 0x17707D, dark: 0x17707D))
    static let settings = CurveTone(name: "reglages", fill: ThemePalette.adaptive(light: 0x4C5563, dark: 0x4C5563))
    static let wealth = CurveTone(name: "patrimoine", fill: ThemePalette.adaptive(light: 0x7D3A6D, dark: 0x7D3A6D))

    /// Bleu nuit, sauf si l'écran Mois l'est déjà.
    static func analysis(_ theme: AccentTheme) -> CurveTone {
        theme == .minuit
            ? CurveTone(name: "analyse-minuit", fill: ThemePalette.adaptive(light: 0x3F3A66, dark: 0x3F3A66))
            : CurveTone(name: "analyse", fill: ThemePalette.adaptive(light: 0x454BA8, dark: 0x454BA8))
    }
}

// MARK: - Ce que l'écran affiche

struct CurveFigure: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

struct CurveReading {
    let label: String
    let value: String
    var figures: [CurveFigure] = []
    /// Masqué quand les montants le sont (un pourcentage reste lisible).
    var isAmount = true
    /// Ligne sous le grand chiffre des écrans principaux (sinon les deux premiers montants secondaires).
    var caption: String?

    var subtitle: String { caption ?? figures.prefix(2).map { "\($0.label) \($0.value)" }.joined(separator: " · ") }
}

/// Choix du mois (ou de l'année), sous les montants.
struct CurvePeriods {
    /// Du plus récent au plus ancien.
    let titles: [String]
    let selected: Int
    let onSelect: (Int) -> Void
}

struct CurveAxisLabel: Equatable {
    let index: Int
    let text: String
}

struct CurveTrace: Equatable {
    /// Une valeur par jour ou par mois.
    let values: [Double]
    var isSoftened = false
    var selected: Int?
    /// Point creux : aujourd'hui, quand une autre date est choisie.
    var today: Int?
    /// Petits points : échéances à venir.
    var marks: [Int] = []
    /// Ligne pointillée (zéro, objectif).
    var reference: Double?
    /// Dates sous la courbe.
    var axis: [CurveAxisLabel] = []
}

/// Défilement de la liste, lu seulement par la zone colorée : la liste n'est pas redessinée à chaque image.
@Observable
@MainActor
final class CurveScroll {
    /// 0 : courbe entière ; 1 : réduite.
    private(set) var progress: CGFloat = 0
    /// Étirement au-delà du haut (tirer pour actualiser).
    private(set) var pull: CGFloat = 0

    func update(offset: CGFloat, travel: CGFloat) {
        let newProgress = travel > 0 ? min(1, max(0, offset / travel)) : 0
        let newPull = max(0, -offset)
        if newProgress != progress { progress = newProgress }
        if newPull != pull { pull = newPull }
    }
}

// MARK: - Position des éléments

struct CurveLayout {
    let width: CGFloat
    let height: CGFloat
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let numberSize: CGFloat
    let hasAxis: Bool

    static let buttonHeight: CGFloat = 42
    static let periodHeight: CGFloat = 38
    private static let curveHeight: CGFloat = 96

    private func mix(_ expanded: CGFloat, _ collapsed: CGFloat, _ progress: CGFloat) -> CGFloat {
        expanded + (collapsed - expanded) * progress
    }

    var labelTop: CGFloat { safeTop + 60 }
    var numberTop: CGFloat { safeTop + 81 }
    var captionTop: CGFloat { numberTop + numberSize * 1.1 + 2 }
    /// Bas de l'en-tête une fois la courbe réduite : une simple barre avec le montant.
    var barBottom: CGFloat { safeTop + 56 }

    func curveTop(_ p: CGFloat) -> CGFloat { mix(captionTop + Self.periodHeight + 38, barBottom, p) }
    func curveBottom(_ p: CGFloat) -> CGFloat { mix(captionTop + Self.periodHeight + 38 + Self.curveHeight, barBottom, p) }
    func listTop(_ p: CGFloat) -> CGFloat { mix(curveBottom(0) + (hasAxis ? 30 : 8), barBottom, p) }

    /// Distance de défilement qui fait passer la courbe d'entière à réduite.
    var travel: CGFloat { listTop(0) - listTop(1) }
    var listHeight: CGFloat { max(0, height - listTop(1)) }
}

// MARK: - Écran

struct CurveScreen<Content: View>: View {
    let tab: Int
    let tone: CurveTone
    let reading: CurveReading
    let trace: CurveTrace
    let isMasked: Bool
    var isBusy = false
    /// Change quand la liste montre autre chose : on repart de son début.
    var listKey: AnyHashable = 0
    let onSelect: (Int) -> Void
    var onReset: (() -> Void)?
    var resetTitle = "Aujourd’hui"
    var periods: CurvePeriods?
    /// Rouvre la courbe si elle est réduite (simulation d'une dépense).
    var needsWholeCurve = false
    var onRefresh: (() async -> Void)?
    @ViewBuilder let content: () -> Content

    @State private var scroll = CurveScroll()
    @State private var position = ScrollPosition(edge: .top)
    @State private var owner = UUID()
    @State private var isRefreshing = false
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 62
    @Environment(CurveChrome.self) private var chrome
    @Environment(ProfileManager.self) private var profileManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static var pullDistance: CGFloat { 72 }

    var body: some View {
        GeometryReader { geo in
            let layout = CurveLayout(
                width: geo.size.width,
                height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom,
                safeTop: geo.safeAreaInsets.top,
                safeBottom: geo.safeAreaInsets.bottom,
                numberSize: min(heroSize, 92),
                hasAxis: !trace.axis.isEmpty
            )
            ZStack(alignment: .top) {
                CurvePalette.background
                CurveStage(scroll: scroll, layout: layout, tone: tone, trace: trace, isMasked: isMasked)
                    .contentShape(Rectangle())
                    .onTapGesture { touch($0.x, layout: layout) }
                    .gesture(CurveScrubGesture { scrub($0, layout: layout) })
                    .accessibilityElement()
                    .accessibilityLabel(reading.label)
                    .accessibilityValue(isMasked && reading.isAmount ? "Montant masqué" : reading.value)
                    .accessibilityAdjustableAction { direction in
                        let step = direction == .increment ? 1 : -1
                        select((trace.selected ?? trace.values.count - 1) + step)
                    }
                list(layout)
                CurveHeader(
                    scroll: scroll, layout: layout, tone: tone, reading: reading, isMasked: isMasked,
                    isBusy: isBusy || isRefreshing, onReset: onReset, resetTitle: resetTitle, periods: periods
                )
            }
            .frame(width: layout.width, height: layout.height)
            .ignoresSafeArea()
        }
        .background(CurvePalette.background.ignoresSafeArea())
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onAppear { chrome.show(tab, owner: owner, tone: tone) }
        #if DEBUG
        // Captures d'écran automatiques : montrer la courbe réduite.
        .task {
            let offset = UserDefaults.standard.double(forKey: "courbeDefilement")
            guard offset > 0 else { return }
            try? await Task.sleep(for: .seconds(4))
            position.scrollTo(y: offset)
        }
        #endif
        .onDisappear { chrome.hide(tab, owner: owner) }
        .onChange(of: tone) { _, new in chrome.show(tab, owner: owner, tone: new) }
        .onChange(of: needsWholeCurve) { _, isNeeded in if isNeeded { reopen() } }
    }

    private func list(_ layout: CurveLayout) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                // Laisse voir la courbe entière ; en défilant, la liste monte et la courbe se réduit d'autant.
                Color.clear
                    .frame(height: layout.travel)
                    .contentShape(Rectangle())
                    .onTapGesture { touch($0.x, layout: layout) }
                    .gesture(CurveScrubGesture { scrub($0, layout: layout) })
                    .accessibilityHidden(true)
                VStack(spacing: CurvePalette.cardSpacing) { content() }
                    .padding(.horizontal, CurvePalette.cardMargin)
                    .padding(.top, 10)
                    .padding(.bottom, 24 + layout.safeBottom)
                    .contentShape(Rectangle())
                    .gesture(CurveProfileSwipe { profileManager.switchToNeighbor($0) })
            }
            .frame(minHeight: layout.listHeight + layout.travel, alignment: .top)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .scrollPosition($position)
        .scrollTargetBehavior(CurveSnap(travel: layout.travel))
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            scroll.update(offset: offset, travel: layout.travel)
        }
        .onScrollPhaseChange { old, new in
            if old == .interacting, new != .interacting, scroll.pull > Self.pullDistance { refresh() }
        }
        .onChange(of: listKey) {
            // Courbe réduite : la garder réduite, mais montrer le début du nouveau contenu.
            if scroll.progress >= 1 { position.scrollTo(y: layout.travel) }
        }
        .frame(height: layout.listHeight)
        .padding(.top, layout.listTop(1))
    }

    // MARK: Gestes

    private func touch(_ x: CGFloat, layout: CurveLayout) {
        if scroll.progress > 0.5 {
            reopen()
        } else {
            scrub(x, layout: layout)
        }
    }

    private func scrub(_ x: CGFloat, layout: CurveLayout) {
        guard trace.values.count > 1, layout.width > 0 else { return }
        if scroll.progress > 0.5 { reopen() }
        select(Int((x / layout.width * CGFloat(trace.values.count - 1)).rounded()))
    }

    private func select(_ index: Int) {
        guard !trace.values.isEmpty else { return }
        let clamped = min(trace.values.count - 1, max(0, index))
        guard clamped != trace.selected else { return }
        HapticService.selection()
        onSelect(clamped)
    }

    private func reopen() {
        withAnimation(reduceMotion ? nil : AppMotion.easeMedium) { position.scrollTo(y: 0) }
    }

    private func refresh() {
        guard let onRefresh, !isRefreshing else { return }
        HapticService.lightTap()
        isRefreshing = true
        Task { @MainActor in
            await onRefresh()
            isRefreshing = false
        }
    }
}

/// Au relâchement, la courbe est entière ou réduite, jamais entre les deux.
private struct CurveSnap: ScrollTargetBehavior {
    let travel: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY
        guard y > 0, y < travel else { return }
        target.rect.origin.y = y > travel * 0.4 ? travel : 0
    }
}

/// Glissement horizontal sur la courbe. Un mouvement vertical est laissé à la liste.
private struct CurveScrubGesture: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        onChange(context.converter.localLocation.x)
    }
}

// MARK: - Zone colorée

private struct CurveStage: View {
    let scroll: CurveScroll
    let layout: CurveLayout
    let tone: CurveTone
    let trace: CurveTrace
    let isMasked: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isNight: Bool { colorScheme == .dark }

    var body: some View {
        let p = scroll.progress
        let geometry = CurveGeometry(trace: trace, top: layout.curveTop(p), bottom: layout.curveBottom(p) + scroll.pull)
        ZStack(alignment: .topLeading) {
            let shape = CurveFill(heights: CurveVector(geometry.heights), top: geometry.top, bottom: geometry.bottom)
            Group {
                // Liseré clair sous la courbe ; sur fond noir il se perdrait, un trait le remplace.
                if !isNight {
                    CurveFill(heights: CurveVector(geometry.heights), top: geometry.top + 10, bottom: geometry.bottom + 10)
                        .fill(tone.fill.opacity(0.3))
                        .opacity(1 - p)
                }
                shape.fill(tone.gradient(to: max(0.1, geometry.bottom / max(1, layout.height))))
                // À droite d'aujourd'hui : ce qui est prévu.
                // Voile au pied de la courbe seulement : plus haut, il couperait les boutons et le montant.
                if let today = trace.today {
                    LinearGradient(colors: [tone.text.opacity(0), tone.text.opacity(0.12)], startPoint: .top, endPoint: .bottom)
                        .frame(height: max(0, geometry.bottom - veilTop))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, veilTop)
                        .padding(.leading, max(0, geometry.point(today, width: layout.width).x))
                        .clipShape(shape)
                        .opacity(1 - p)
                }
                if isNight {
                    CurveLine(heights: CurveVector(geometry.heights), top: geometry.top, bottom: geometry.bottom)
                        .stroke(tone.line, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                        .opacity(1 - p)
                }
            }
            .animation(reduceMotion ? nil : AppMotion.easeMedium, value: trace.values)

            if let y = geometry.referenceY {
                Path { path in
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: layout.width, y: y))
                }
                .stroke(CurvePalette.dim.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 5]))
                .opacity(1 - p)
            }

            ForEach(trace.marks.filter { $0 != trace.selected }, id: \.self) { index in
                Circle()
                    .fill(CurvePalette.background)
                    .stroke(isNight ? tone.line : tone.fill, lineWidth: 2)
                    .frame(width: 9, height: 9)
                    .position(geometry.point(index, width: layout.width))
            }
            .opacity(1 - p)

            if let today = trace.today, today != trace.selected {
                Circle()
                    .fill(isNight ? tone.line : tone.fill)
                    .stroke(CurvePalette.background, lineWidth: 3)
                    .frame(width: 13, height: 13)
                    .position(geometry.point(today, width: layout.width))
                    .opacity(1 - p)
            }

            if let selected = trace.selected, trace.values.indices.contains(selected) {
                let point = geometry.point(selected, width: layout.width)
                let threadTop = layout.captionTop + CurveLayout.periodHeight + 6
                if point.y - 24 > threadTop {
                    Path { path in
                        path.move(to: CGPoint(x: point.x, y: max(threadTop, point.y - 100)))
                        path.addLine(to: CGPoint(x: point.x, y: point.y - 20))
                    }
                    .stroke(tone.text.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [2, 4]))
                    .opacity(max(0, 1 - 2 * p))
                }
                Circle()
                    .fill(isNight ? Color.white : tone.fill)
                    .stroke(isNight ? tone.deep : CurvePalette.background, lineWidth: 5)
                    .frame(width: 22, height: 22)
                    .position(point)
                    .opacity(max(0, 1 - 2 * p))
            }

            Group {
                if !isMasked { amounts(geometry) }
                axis(at: layout.curveBottom(p) + scroll.pull + 20)
            }
            .opacity(max(0, 1 - 2.5 * p))
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
    }

    private var veilTop: CGFloat { layout.captionTop + CurveLayout.periodHeight + 6 }

    /// Montants du plus haut point et du dernier, sauf s'ils touchent le point choisi.
    @ViewBuilder
    private func amounts(_ geometry: CurveGeometry) -> some View {
        let last = trace.values.count - 1
        let highest = trace.values.indices.max { trace.values[$0] < trace.values[$1] } ?? 0
        let selectedX = trace.selected.map { geometry.point($0, width: layout.width).x } ?? -100
        ForEach(highest == last ? [last] : [highest, last], id: \.self) { index in
            let point = geometry.point(index, width: layout.width)
            if trace.values.indices.contains(index), abs(point.x - selectedX) > 60 {
                Text(trace.values[index].wholeEuros)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tone.text.opacity(0.9))
                    .fixedSize()
                    .position(x: min(layout.width - 46, max(46, point.x)), y: point.y - 16)
            }
        }
    }

    private func axis(at y: CGFloat) -> some View {
        let last = max(1, trace.values.count - 1)
        return ForEach(trace.axis, id: \.index) { label in
            let x = CGFloat(label.index) / CGFloat(last) * layout.width
            Text(label.text)
                .font(.footnote)
                .foregroundStyle(CurvePalette.dim)
                .lineLimit(1)
                .frame(width: 110, alignment: label.index == 0 ? .leading : label.index == last ? .trailing : .center)
                .position(x: min(layout.width - 55 - CurvePalette.margin, max(55 + CurvePalette.margin, x)), y: y)
        }
    }
}

/// Valeurs ramenées à des hauteurs entre 0 (bas) et 1 (haut).
private struct CurveGeometry {
    let heights: [Double]
    let top: CGFloat
    let bottom: CGFloat
    let referenceY: CGFloat?
    private let count: Int

    init(trace: CurveTrace, top: CGFloat, bottom: CGFloat) {
        let samples = CurveSampler.samples(trace.values, softened: trace.isSoftened)
        var low = samples.min() ?? 0
        var high = samples.max() ?? 0
        if let reference = trace.reference {
            low = min(low, reference)
            high = max(high, reference)
        }
        let span = high - low
        // Valeurs toutes identiques : ligne droite à mi-hauteur.
        let height: (Double) -> Double = { span > 0.005 ? ($0 - low) / span : 0.5 }
        heights = samples.map(height)
        self.top = top
        self.bottom = bottom
        referenceY = trace.reference.map { bottom - CGFloat(height($0)) * (bottom - top) }
        count = trace.values.count
    }

    func point(_ index: Int, width: CGFloat) -> CGPoint {
        let fraction = count > 1 ? Double(index) / Double(count - 1) : 0.5
        let y = bottom - CGFloat(CurveSampler.value(heights, at: fraction)) * (bottom - top)
        return CGPoint(x: min(width - 16, max(16, CGFloat(fraction) * width)), y: y)
    }
}

struct CurveFill: Shape {
    var heights: CurveVector
    let top: CGFloat
    let bottom: CGFloat

    var animatableData: CurveVector {
        get { heights }
        set { heights = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: rect.width, y: 0))
        let count = heights.values.count
        guard count > 1 else { return path }
        for index in stride(from: count - 1, through: 0, by: -1) {
            path.addLine(to: CGPoint(
                x: rect.width * CGFloat(index) / CGFloat(count - 1),
                y: bottom - CGFloat(heights.values[index]) * (bottom - top)
            ))
        }
        path.closeSubpath()
        return path
    }
}

/// Le bord seul de `CurveFill`.
private struct CurveLine: Shape {
    var heights: CurveVector
    let top: CGFloat
    let bottom: CGFloat

    var animatableData: CurveVector {
        get { heights }
        set { heights = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let count = heights.values.count
        guard count > 1 else { return Path() }
        return Path { path in
            path.addLines(heights.values.enumerated().map { index, height in
                CGPoint(x: rect.width * CGFloat(index) / CGFloat(count - 1), y: bottom - CGFloat(height) * (bottom - top))
            })
        }
    }
}

struct CurveVector: VectorArithmetic {
    var values: [Double]

    init(_ values: [Double]) { self.values = values }

    static var zero: CurveVector { CurveVector([]) }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
    mutating func scale(by factor: Double) { values = values.map { $0 * factor } }

    static func + (lhs: CurveVector, rhs: CurveVector) -> CurveVector { combine(lhs, rhs, +) }
    static func - (lhs: CurveVector, rhs: CurveVector) -> CurveVector { combine(lhs, rhs, -) }

    private static func combine(_ lhs: CurveVector, _ rhs: CurveVector, _ operation: (Double, Double) -> Double) -> CurveVector {
        let count = max(lhs.values.count, rhs.values.count)
        return CurveVector((0..<count).map { index in
            operation(
                index < lhs.values.count ? lhs.values[index] : 0,
                index < rhs.values.count ? rhs.values[index] : 0
            )
        })
    }
}

// MARK: - En-tête

private struct CurveHeader: View {
    let scroll: CurveScroll
    let layout: CurveLayout
    let tone: CurveTone
    let reading: CurveReading
    let isMasked: Bool
    let isBusy: Bool
    let onReset: (() -> Void)?
    let resetTitle: String
    let periods: CurvePeriods?
    @Environment(ProfilePreferences.self) private var prefs

    var body: some View {
        let p = scroll.progress
        let details = max(0, 1 - 2.2 * p)
        let textWidth = max(0, layout.width - 2 * CurvePalette.margin)
        ZStack(alignment: .topLeading) {
            CurveTopBar(reading: reading, isMasked: isMasked, isBusy: isBusy, compact: max(0, (p - 0.6) / 0.4))
                .padding(.horizontal, 14)
                .offset(y: layout.safeTop + 5)

            Group {
                labelRow(width: textWidth)
                amountRow(width: textWidth)
                captionRow(width: textWidth)
            }
            .offset(y: -30 * p)
            .opacity(details)
            .allowsHitTesting(details > 0.5)
            .accessibilityHidden(details < 0.5)
        }
        .foregroundStyle(tone.text)
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
    }

    private func labelRow(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(reading.label)
                .font(.body.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if isBusy || scroll.pull > 24 {
                ProgressView()
                    .controlSize(.small)
                    .tint(tone.text)
                    .opacity(isBusy ? 1 : Double(min(1, scroll.pull / 72)))
            }
        }
        .frame(width: width, alignment: .leading)
        .offset(x: CurvePalette.margin, y: layout.labelTop)
        .allowsHitTesting(false)
    }

    private func amountRow(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            amount
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .contentTransition(.numericText())
                .blur(radius: isMasked && reading.isAmount ? 18 : 0)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
            Button {
                HapticService.selection()
                prefs.maskAmounts.toggle()
            } label: {
                Image(systemName: isMasked ? "eye.slash" : "eye")
                    .font(.body)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, -10)
            .accessibilityLabel(isMasked ? "Afficher les montants" : "Masquer les montants")
        }
        .frame(width: width, height: layout.numberSize * 1.1, alignment: .leading)
        .offset(x: CurvePalette.margin, y: layout.numberTop)
    }

    private func captionRow(width: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text(reading.subtitle)
                .font(.subheadline)
                .monospacedDigit()
                .opacity(0.88)
                .blur(radius: isMasked && reading.subtitle.contains("€") ? 7 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .allowsHitTesting(false)
            if let onReset {
                Button(resetTitle) {
                    HapticService.selection()
                    onReset()
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: CurveLayout.periodHeight)
                .background(tone.text.opacity(0.16), in: Capsule())
                .buttonStyle(.plain)
                .fixedSize()
            } else if let periods {
                CurvePeriodPicker(periods: periods, tone: tone)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize()
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(width: width, height: CurveLayout.periodHeight, alignment: .leading)
        .offset(x: CurvePalette.margin, y: layout.captionTop)
    }

    /// Les centimes en plus petit : le chiffre qui compte se lit d'abord.
    private var amount: Text {
        let value = reading.value
        func sized(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }
        guard let comma = value.firstIndex(of: ",") else { return Text(value).font(sized(layout.numberSize)) }
        return Text(String(value[..<comma])).font(sized(layout.numberSize))
            + Text(String(value[comma...])).font(sized(layout.numberSize * 0.52))
    }
}

/// Mois ou année affichés, avec un menu pour en changer.
private struct CurvePeriodPicker: View {
    let periods: CurvePeriods
    let tone: CurveTone

    var body: some View {
        Menu {
            Picker("Période", selection: Binding(get: { periods.selected }, set: { select($0) })) {
                ForEach(Array(periods.titles.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(periods.titles.indices.contains(periods.selected) ? periods.titles[periods.selected] : "")
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
            }
            .foregroundStyle(tone.text)
            .padding(.horizontal, 14)
            .frame(height: CurveLayout.periodHeight)
            .background(tone.text.opacity(0.16), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Changer de période")
    }

    private func select(_ index: Int) {
        guard index != periods.selected else { return }
        HapticService.selection()
        periods.onSelect(index)
    }
}

/// Montants secondaires sous le grand chiffre.
struct CurveFigures: View {
    let figures: [CurveFigure]
    let tone: CurveTone
    let isMasked: Bool

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(figures.enumerated()), id: \.element.id) { index, figure in
                if index > 0 {
                    Rectangle()
                        .fill(tone.text.opacity(0.3))
                        .frame(width: 1.5, height: 40)
                }
                figureText(figure)
            }
        }
    }

    private func figureText(_ figure: CurveFigure) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure.label)
                .font(.footnote)
            Text(figure.value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .blur(radius: isMasked && figure.value.contains("€") ? 8 : 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Lignes de liste

struct CurveRow: View {
    let title: String
    var detail: String?
    var value: String?
    var valueColor: Color = CurvePalette.ink
    var detailColor: Color = CurvePalette.dim
    var isMasked = false
    var isFaded = false
    var isStruck = false
    var showsChevron = false
    /// Part de 0 à 1 : barre sous la ligne.
    var share: Double?
    var barColor: Color = CurvePalette.ink
    var icon: String?
    var iconColor: Color = CurvePalette.dim
    /// Sans icône parlante : l'initiale du nom, avec une couleur propre à ce nom.
    var hasInitial = false
    /// Échéance : la date remplace l'icône.
    var date: Date?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                if let date {
                    CurveDayTile(date: date)
                } else if icon != nil || hasInitial {
                    CurveTile(icon: icon, name: title, color: iconColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .strikethrough(isStruck)
                        .lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(detailColor)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let value {
                    Text(value)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .strikethrough(isStruck)
                        .foregroundStyle(valueColor)
                        .lineLimit(1)
                        .fixedSize()
                        .blur(radius: isMasked ? 8 : 0)
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CurvePalette.dim.opacity(0.6))
                }
            }
            if let share {
                GeometryReader { geo in
                    Capsule().fill(CurvePalette.soft)
                    Capsule().fill(barColor).frame(width: geo.size.width * min(1, max(0, share)))
                }
                .frame(height: 6)
            }
        }
        .foregroundStyle(CurvePalette.ink)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .opacity(isStruck ? 0.5 : isFaded ? 0.72 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Pastille au début d'une ligne : icône de la catégorie, ou initiale du nom.
private struct CurveTile: View {
    let icon: String?
    let name: String
    let color: Color

    private static let colors = ["#5B7DB1", "#4E9A85", "#B5764C", "#9A6FA8", "#B2607A", "#6E8B4E", "#4F8FA3", "#A38A3F"]
        .compactMap { Color(hex: $0) }

    private var tint: Color {
        guard icon == nil else { return color }
        // `hashValue` change à chaque lancement : somme stable des caractères.
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return Self.colors[sum % Self.colors.count]
    }

    var body: some View {
        Group {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
            } else {
                Text(name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: AppTypography.iconSizeSmall + 2, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(tint)
        .frame(width: AppDesign.iconBackgroundSizeSmall, height: AppDesign.iconBackgroundSizeSmall)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius))
        .accessibilityHidden(true)
    }
}

/// Onglets internes : une rangée qui défile, collée en haut de la liste.
struct CurveTabs<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.value) { option in
                        let isSelected = option.value == selection
                        Button {
                            guard !isSelected else { return }
                            HapticService.selection()
                            selection = option.value
                            withAnimation(AppMotion.easeShort) { proxy.scrollTo(option.value, anchor: .center) }
                        } label: {
                            Text(option.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSelected ? CurvePalette.card : CurvePalette.dim)
                                .padding(.horizontal, 15)
                                .frame(height: 42)
                                .background(isSelected ? CurvePalette.ink : CurvePalette.card, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .id(option.value)
                    }
                }
                .padding(.horizontal, CurvePalette.cardMargin)
            }
            .scrollIndicators(.hidden)
            // Onglet choisi ailleurs que par une touche : le montrer en entier.
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, new in proxy.scrollTo(new, anchor: .center) }
        }
        .padding(.vertical, 4)
        .background(CurvePalette.background)
        .padding(.horizontal, -CurvePalette.cardMargin)
    }
}

/// Raccourci en pilule grise vers un autre écran.
struct CurveChip: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CurvePalette.ink)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(CurvePalette.card, in: Capsule())
    }
}

/// Ligne jaune : un point à surveiller.
struct CurveNote: View {
    let title: String
    let detail: String?
    var isMasked = false
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .blur(radius: isMasked ? 6 : 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Ne plus afficher")
            }
        }
        .foregroundStyle(CurvePalette.onWarning)
        .padding(.leading, 16)
        .padding(.trailing, onDismiss == nil ? 16 : 4)
        .padding(.vertical, onDismiss == nil ? 12 : 6)
        .background(CurvePalette.warning, in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .contentShape(Rectangle())
    }
}

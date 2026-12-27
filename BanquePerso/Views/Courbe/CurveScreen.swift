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
    /// Jour choisi sur la courbe.
    static let dot = ThemePalette.adaptive(light: 0xE8A94A, dark: 0xE8A94A)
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

    /// Point du jour choisi : doré, ou foncé sur le jaune.
    var dot: Color { isDark ? CurvePalette.dot : text }

    // Une nuance du thème par onglet : on reconnaît le profil à la famille de couleurs, l'onglet à la nuance.
    // Réglées à la main : texte blanc lisible, et aucune proche du rouge du découvert.
    static func month(_ theme: AccentTheme) -> CurveTone { CurveTone(name: "mois-\(theme.rawValue)", fill: theme.accentFill) }
    static func charges(_ theme: AccentTheme) -> CurveTone { shade("charges", theme, shades(theme).charges) }
    static func analysis(_ theme: AccentTheme) -> CurveTone { shade("analyse", theme, shades(theme).analysis) }
    static func wealth(_ theme: AccentTheme) -> CurveTone { shade("patrimoine", theme, shades(theme).wealth) }
    static let tight = CurveTone(name: "serre", fill: CurvePalette.warning, text: CurvePalette.onWarning, isDark: false)
    static let overdraft = CurveTone(name: "decouvert", fill: ThemePalette.adaptive(light: 0xB23A2E, dark: 0xB23A2E))

    private static func shade(_ name: String, _ theme: AccentTheme, _ hex: UInt32) -> CurveTone {
        CurveTone(name: "\(name)-\(theme.rawValue)", fill: ThemePalette.adaptive(light: hex, dark: hex))
    }

    private static func shades(_ theme: AccentTheme) -> (charges: UInt32, analysis: UInt32, wealth: UInt32) {
        switch theme {
        case .foret: return (0x00513A, 0x00665E, 0x3F7340)
        case .lagon: return (0x005667, 0x006A94, 0x058179)
        case .minuit: return (0x201F6C, 0x4B3B91, 0x1A549A)
        case .iris: return (0x482B9C, 0x6E3DAE, 0x3E56C3)
        case .pivoine: return (0x9E215A, 0xAB317D, 0xA54899)
        case .bordeaux: return (0x61152A, 0x782C50, 0x7E3E6F)
        case .braise: return (0x8F3C12, 0xB15500, 0xAB6600)
        case .encre: return (0x1E1D23, 0x434554, 0x575A6A)
        }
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
    /// Point où l'on revient (aujourd'hui, en général) : plus facile à atteindre au doigt que les autres.
    var home: Int?
    /// La courbe va plus loin qu'aujourd'hui.
    var hasForecast = false
    /// Jour du salaire : il sort par le haut, sinon il aplatit tout le reste du mois.
    var salary: Int?
    /// Point le plus bas à venir, affiché avec son montant.
    var lowest: Int?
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
    /// Grande courbe, un peu moins haute sur un petit écran.
    private var curveHeight: CGFloat { min(176, max(110, height * 0.2)) }

    private func mix(_ expanded: CGFloat, _ collapsed: CGFloat, _ progress: CGFloat) -> CGFloat {
        expanded + (collapsed - expanded) * progress
    }

    var labelTop: CGFloat { safeTop + 60 }
    var numberTop: CGFloat { safeTop + 81 }
    var captionTop: CGFloat { numberTop + numberSize * 1.05 + 2 }
    /// Bas de l'en-tête une fois la courbe réduite : une simple barre avec le montant.
    var barBottom: CGFloat { safeTop + 56 }

    func curveTop(_ p: CGFloat) -> CGFloat { mix(captionTop + Self.periodHeight + 38, barBottom, p) }
    func curveBottom(_ p: CGFloat) -> CGFloat { mix(captionTop + Self.periodHeight + 38 + curveHeight, barBottom, p) }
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
    @State private var departure: CurveDeparture?
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 86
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
                numberSize: min(heroSize, 104),
                hasAxis: !trace.axis.isEmpty
            )
            ZStack(alignment: .top) {
                CurvePalette.background
                CurveStage(scroll: scroll, layout: layout, tone: tone, trace: trace, isMasked: isMasked, departure: departure)
                    .onChange(of: trace, initial: true) {
                        prepareOpening(layout)
                        // Les autres onglets restent en mémoire et se mettent à jour aussi.
                        if chrome.lastCurve?.tab == tab { rememberCurve() }
                    }
                    .onChange(of: tone) {
                        prepareOpening(layout)
                        if chrome.lastCurve?.tab == tab { rememberCurve() }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { touch($0.x, layout: layout) }
                    .gesture(scrubGesture(layout))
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
                    isBusy: isBusy || isRefreshing, onReset: onReset, resetTitle: resetTitle, periods: periods,
                    isArriving: departure != nil
                )
            }
            .frame(width: layout.width, height: layout.height)
            .ignoresSafeArea()
        }
        .background(CurvePalette.background.ignoresSafeArea())
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onAppear {
            chrome.show(tab, owner: owner, tone: tone)
            arrive()
        }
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

    /// Nouvel onglet : sa courbe et sa couleur partent de celles de l'onglet quitté.
    private func arrive() {
        // Même onglet : retour d'une page de détail ou changement de profil.
        let last = chrome.lastCurve
        rememberCurve()
        guard let last, last.tab != tab, !reduceMotion else { return }
        departure = last
        Task { @MainActor in
            // Une image avec l'ancienne courbe, sinon il n'y a rien à animer.
            try? await Task.sleep(for: .milliseconds(20))
            withAnimation(AppMotion.curveTab) { departure = nil }
        }
    }

    private func rememberCurve() {
        let geometry = CurveGeometry(trace: trace, top: 0, bottom: 1)
        chrome.lastCurve = CurveDeparture(tab: tab, heights: geometry.heights, fill: tone.fill)
    }

    /// Donne la courbe de l'accueil à l'ouverture de l'app, qui se termine dessus.
    private func prepareOpening(_ layout: CurveLayout) {
        guard tab == CurveTab.month else { return }
        CurveLanding.shared.update(
            heights: CurveGeometry(trace: trace, top: 0, bottom: 1).heights,
            layout: layout, scroll: scroll, fill: tone.fill, isLoaded: trace.values.count > 2
        )
    }

    private func list(_ layout: CurveLayout) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                // Laisse voir la courbe entière ; en défilant, la liste monte et la courbe se réduit d'autant.
                Color.clear
                    .frame(height: layout.travel)
                    .contentShape(Rectangle())
                    .onTapGesture { touch($0.x, layout: layout) }
                    .gesture(scrubGesture(layout))
                    .accessibilityHidden(true)
                VStack(spacing: CurvePalette.cardSpacing) { content() }
                    .arriving(departure != nil, rise: 14)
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
            scrub(x, layout: layout, isDragging: false)
        }
    }

    private func scrubGesture(_ layout: CurveLayout) -> CurveScrubGesture {
        CurveScrubGesture {
            scrub($0, layout: layout, isDragging: true)
        } onEnd: { start, end, velocity in
            // Un geste vif vers aujourd'hui s'y arrête, au lieu de le dépasser.
            guard let home = trace.home, CurveScrub.stops(
                on: home, from: start, to: end, velocity: velocity, width: layout.width, count: trace.values.count
            ) else { return }
            withAnimation(reduceMotion ? nil : AppMotion.easeShort) { select(home) }
        }
    }

    private func scrub(_ x: CGFloat, layout: CurveLayout, isDragging: Bool) {
        guard trace.values.count > 1, layout.width > 0 else { return }
        if scroll.progress > 0.5 { reopen() }
        select(CurveScrub.index(
            at: x, width: layout.width, count: trace.values.count, home: trace.home,
            isHeld: isDragging && trace.selected == trace.home
        ))
    }

    private func select(_ index: Int) {
        guard !trace.values.isEmpty else { return }
        let clamped = min(trace.values.count - 1, max(0, index))
        guard clamped != trace.selected else { return }
        // Un cran plus marqué en repassant sur aujourd'hui.
        if clamped == trace.home { HapticService.lightTap() } else { HapticService.selection() }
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
    /// Départ, arrivée et vitesse du doigt.
    let onEnd: (CGFloat, CGFloat, CGFloat) -> Void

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
        let x = context.converter.localLocation.x
        switch recognizer.state {
        case .began, .changed:
            onChange(x)
        case .ended:
            onEnd(x - recognizer.translation(in: recognizer.view).x, x, recognizer.velocity(in: recognizer.view).x)
        default:
            break
        }
    }
}

// MARK: - Changement d'onglet

/// Courbe et couleur d'un onglet qu'on quitte.
struct CurveDeparture {
    let tab: Int
    let heights: [Double]
    let fill: Color
}

private extension View {
    /// Montants, repères et cartes du nouvel onglet : ils arrivent pendant que la courbe se transforme.
    func arriving(_ isArriving: Bool, rise: CGFloat = 0) -> some View {
        opacity(isArriving ? 0 : 1).offset(y: isArriving ? rise : 0)
    }
}

// MARK: - Zone colorée

private struct CurveStage: View {
    let scroll: CurveScroll
    let layout: CurveLayout
    let tone: CurveTone
    let trace: CurveTrace
    let isMasked: Bool
    /// Changement d'onglet : courbe et couleur de l'onglet précédent, le temps d'une image.
    let departure: CurveDeparture?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = scroll.progress
        let geometry = CurveGeometry(trace: trace, top: layout.curveTop(p), bottom: layout.curveBottom(p) + scroll.pull)
        ZStack(alignment: .topLeading) {
            if trace.values.count > 1 {
                hatching(geometry).opacity(1 - p)
            }
            let shape = CurveFill(heights: CurveVector(departure?.heights ?? geometry.heights), top: geometry.top, bottom: geometry.bottom)
            Group {
                shape.fill(departure?.fill ?? tone.fill)
            }
            .animation(reduceMotion ? nil : AppMotion.easeMedium, value: trace.values)

            ZStack(alignment: .topLeading) {
                if let y = geometry.referenceY {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: layout.width, y: y))
                    }
                    .stroke(CurvePalette.dim.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 5]))
                    .opacity(1 - p)
                }

                if let today = trace.today, today != trace.selected {
                    Circle()
                        .fill(tone.fill)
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
                        .fill(tone.dot)
                        .stroke(CurvePalette.background, lineWidth: 6)
                        .frame(width: 26, height: 26)
                        .position(point)
                        .opacity(max(0, 1 - 2 * p))
                }

                Group {
                    if !isMasked { amounts(geometry) }
                    axis(at: layout.curveBottom(p) + scroll.pull + 20)
                }
                .opacity(max(0, 1 - 2.5 * p))
            }
            .arriving(departure != nil)
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
    }

    /// Sous la courbe, de plus en plus légères vers le bas. La couleur du haut, dessinée après, les découpe.
    private func hatching(_ geometry: CurveGeometry) -> some View {
        CurveHatch()
            .stroke(tone.fill.opacity(colorScheme == .dark ? 0.7 : 0.38), lineWidth: 1.8)
            .frame(width: layout.width, height: max(0, geometry.bottom - geometry.top + 26))
            .clipped()
            .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            .offset(y: geometry.top)
            .accessibilityHidden(true)
    }

    /// Le montant le plus bas à venir ; sinon ceux du plus haut point et du dernier, sauf s'ils touchent le point choisi.
    @ViewBuilder
    private func amounts(_ geometry: CurveGeometry) -> some View {
        if let lowest = trace.lowest {
            lowestAmount(lowest, geometry)
        } else if !trace.hasForecast {
            extremes(geometry)
        }
    }

    @ViewBuilder
    private func lowestAmount(_ index: Int, _ geometry: CurveGeometry) -> some View {
        let half: CGFloat = 82
        let x = min(layout.width - half - 8, max(half + 8, geometry.x(index, width: layout.width)))
        // Au-dessus de la courbe sur toute la largeur du texte, sinon il déborderait sur le fond clair.
        let y = geometry.highestY(from: x - half, to: x + half, width: layout.width) - 15
        let selectedX = trace.selected.map { geometry.x($0, width: layout.width) } ?? -200
        if trace.values.indices.contains(index), abs(x - selectedX) > half + 18, y > layout.captionTop + CurveLayout.periodHeight + 10 {
            Text("Au plus bas \(trace.values[index].wholeEuros)")
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tone.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 2 * half)
                .position(x: x, y: y)
        }
    }

    @ViewBuilder
    private func extremes(_ geometry: CurveGeometry) -> some View {
        let last = trace.values.count - 1
        let highest = trace.values.indices.max { trace.values[$0] < trace.values[$1] } ?? 0
        let selectedX = trace.selected.map { geometry.point($0, width: layout.width).x } ?? -100
        ForEach(highest == last ? [last] : [highest, last], id: \.self) { index in
            let x = min(layout.width - 46, max(46, geometry.x(index, width: layout.width)))
            // Même montant que le grand chiffre : inutile de le répéter.
            let isRepeated = trace.selected.map { trace.values.indices.contains($0) && trace.values[$0] == trace.values[index] } ?? false
            if trace.values.indices.contains(index), !isRepeated, abs(x - selectedX) > 60 {
                Text(trace.values[index].wholeEuros)
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(tone.text.opacity(0.9))
                    .fixedSize()
                    .position(x: x, y: geometry.highestY(from: x - 30, to: x + 30, width: layout.width) - 14)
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
        let samples = CurveSampler.samples(CurveSampler.capped(trace.values, at: trace.salary), softened: trace.isSoftened)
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

    func x(_ index: Int, width: CGFloat) -> CGFloat {
        count > 1 ? CGFloat(index) / CGFloat(count - 1) * width : width / 2
    }

    /// Sommet de la courbe entre deux positions horizontales.
    func highestY(from left: CGFloat, to right: CGFloat, width: CGFloat) -> CGFloat {
        let tallest = stride(from: left, through: right, by: 6)
            .map { CurveSampler.value(heights, at: Double($0 / max(1, width))) }.max() ?? 0
        return bottom - CGFloat(tallest) * (bottom - top)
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

/// Traits obliques réguliers.
private struct CurveHatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: rect.minX, through: rect.maxX + rect.height, by: 10) {
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x - rect.height, y: rect.maxY))
        }
        return path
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
    let isArriving: Bool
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
            .arriving(isArriving)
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
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .allowsHitTesting(false)
            if isBusy || scroll.pull > 24 {
                ProgressView()
                    .controlSize(.small)
                    .tint(tone.text)
                    .opacity(isBusy ? 1 : Double(min(1, scroll.pull / 72)))
            }
            Spacer(minLength: 0)
            // Ici plutôt qu'à côté du montant, qui a besoin de toute la largeur.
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
        .frame(width: width, height: 24, alignment: .leading)
        .offset(x: CurvePalette.margin, y: layout.labelTop)
    }

    private func amountRow(width: CGFloat) -> some View {
        amount
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .contentTransition(.numericText())
            .blur(radius: isMasked && reading.isAmount ? 22 : 0)
            .frame(width: width, height: layout.numberSize * 1.05, alignment: .leading)
            // Le dessin du premier chiffre commence un peu après son bord.
            .offset(x: CurvePalette.margin - 3, y: layout.numberTop)
            .allowsHitTesting(false)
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
        let size = layout.numberSize
        func sized(_ text: Substring, _ size: CGFloat, spacing: CGFloat) -> Text {
            Text(String(text)).font(CurveFont.hero(size)).kerning(spacing * size)
        }
        guard let comma = value.firstIndex(of: ",") else { return sized(value[...], size, spacing: CurveFont.heroSpacing) }
        let whole = value[..<comma]
        // Un peu d'air avant la virgule, sinon elle disparaît contre le dernier chiffre.
        return sized(whole.dropLast(), size, spacing: CurveFont.heroSpacing)
            + sized(whole.suffix(1), size, spacing: 0.06)
            + sized(value[comma...], size * 0.45, spacing: 0.02)
    }
}

/// Police des grands montants : Bricolage Grotesque, réduite à une graisse, avec l'espace fine des milliers en plus.
enum CurveFont {
    private static let name = "BricolageChiffres-ExtraBold"

    /// Écart entre les chiffres, en part de la taille : serré, sans qu'ils se touchent.
    static let heroSpacing: CGFloat = -0.005

    /// Taille déjà calculée, sans agrandissement supplémentaire.
    static func hero(_ size: CGFloat) -> Font { .custom(name, fixedSize: size) }
    /// Montant principal d'une carte ou d'une page ; suit la taille de texte d'iOS.
    static let title = Font.custom(name, size: 36, relativeTo: .largeTitle)
    static let subtitle = Font.custom(name, size: 23, relativeTo: .title2)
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

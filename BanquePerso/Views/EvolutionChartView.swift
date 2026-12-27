import SwiftUI
import Charts

/// Point pour le graphique d’évolution (date + valeur).
struct EvolutionChartPoint: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Graphique d’évolution type Finary (ligne + area), réutilisable pour Bourse et Mon épargne.
struct EvolutionChartView: View {
    /// Points à afficher (déjà filtrés par période).
    var points: [EvolutionChartPoint]
    /// Point sélectionné au touch (remonte vers la vue parente pour mettre à jour la carte).
    @Binding var selectedPoint: EvolutionChartPoint?
    /// Afficher l’axe X avec les dates (temporalité cohérente sur les deux écrans).
    var showXAxis: Bool = true
    /// Hauteur du graphique.
    var height: CGFloat = 200
    /// Couleur de la courbe et du dégradé (défaut accent app).
    var accentColor: Color = AppDesign.accent
    /// Appliquer le style carte (fond, bordure, ombre) comme en Bourse.
    var useCardStyle: Bool = true
    /// Total actuel de référence pour afficher le gain dans le tooltip (Mon épargne / Bourse). Si nil, pas de tooltip bulle.
    var referenceTotal: Double? = nil
    /// Afficher sous le graphique la plage « Du … au … » et le rappel du touch (option B lisibilité).
    var showRangeCaption: Bool = true

    @State private var selectedPointIndex: Int? = nil
    @State private var cachedYMin: Double = 0
    @State private var cachedYMax: Double = 1
    @State private var cachedDateRangeDays: Double = 0

    private static let plotInsetLeft: CGFloat = 0.14
    private static let plotInsetRight: CGFloat = 0.14
    private static let plotInsetTop: CGFloat = 0.06
    private static let plotInsetBottom: CGFloat = 0.18
    private var yMin: Double { cachedYMin }
    private var yMax: Double { cachedYMax }

    /// Période couverte par les points (en jours) pour adapter l’axe X.
    private var dateRangeDays: Double { cachedDateRangeDays }

    private func recomputeChartBounds() {
        let minVal = points.map(\.value).min() ?? 0
        let maxVal = points.map(\.value).max() ?? 0
        let padding = max((maxVal - minVal) * 0.1, 1)
        cachedYMin = minVal - padding
        cachedYMax = maxVal + padding
        if let first = points.first?.date, let last = points.last?.date {
            cachedDateRangeDays = last.timeIntervalSince(first) / (24 * 3600)
        } else {
            cachedDateRangeDays = 0
        }
    }

    /// Domaine X explicite pour que l’axe couvre toute la plage de données (évite compression/crop).
    private var xScaleDomain: ClosedRange<Date> {
        guard let first = points.first?.date, let last = points.last?.date else {
            let d = Date()
            return d...d
        }
        return first...last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        GeometryReader { geometry in
            Group {
                if showXAxis {
                    chartContent
                        .onAppear { recomputeChartBounds() }
                        .onChange(of: points.count) { recomputeChartBounds() }
                        .chartXAxis {
                            // Courte (≤ 1 mois) : ~5 marques, jour seul pour lisibilité (ex. 7, 14, 21)
                            if dateRangeDays <= 31 {
                                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                                    AxisGridLine(stroke: ChartStyle.gridStroke)
                                        .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity))
                                    AxisValueLabel(format: .dateTime.day().locale(Locale(identifier: "fr_FR")))
                                        .foregroundStyle(.secondary)
                                        .font(.caption2)
                                }
                            } else if dateRangeDays <= 90 {
                                // 3 mois : 3 marques (1 par mois)
                                AxisMarks(values: .stride(by: .month, count: 1)) { _ in
                                    AxisGridLine(stroke: ChartStyle.gridStroke)
                                        .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity))
                                    AxisValueLabel(
                                        format: .dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR")),
                                        collisionResolution: .greedy
                                    )
                                    .foregroundStyle(.secondary)
                                    .font(.caption2)
                                }
                            } else if dateRangeDays <= 365 {
                                // 1 an : 6 marques (tous les 2 mois)
                                AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                                    AxisGridLine(stroke: ChartStyle.gridStroke)
                                        .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity))
                                    AxisValueLabel(
                                        format: .dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR")),
                                        collisionResolution: .greedy
                                    )
                                    .foregroundStyle(.secondary)
                                    .font(.caption2)
                                }
                            } else {
                                // Max (> 1 an) : 6–8 marques (tous les 3 mois)
                                AxisMarks(values: .stride(by: .month, count: 3)) { _ in
                                    AxisGridLine(stroke: ChartStyle.gridStroke)
                                        .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity))
                                    AxisValueLabel(
                                        format: .dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR")),
                                        collisionResolution: .greedy
                                    )
                                    .foregroundStyle(.secondary)
                                    .font(.caption2)
                                }
                            }
                        }
                } else {
                    chartContent
                        .chartXAxis(.hidden)
                }
            }
            .chartYAxis(.hidden)
            .chartXScale(domain: xScaleDomain)
            .chartYScale(domain: yMin...yMax)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .overlay(alignment: .top) {
                chartTooltipView
            }
            .contentShape(Rectangle())
            // simultaneousGesture + mouvement plutôt horizontal : un .gesture(Drag…, distance 0) bloquait
            // le ScrollView (ex. détail Livret A) dès que le doigt partait du graphique.
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { value in
                        guard !points.isEmpty else { return }
                        let t = value.translation
                        guard abs(t.width) > abs(t.height) else { return }
                        let w = geometry.size.width
                        guard w > 0 else { return }
                        let plotLeft = w * Self.plotInsetLeft
                        let plotRight = w * (1 - Self.plotInsetRight)
                        let plotWidth = plotRight - plotLeft
                        guard plotWidth > 0 else { return }
                        let touchX = value.location.x
                        let fraction = (touchX - plotLeft) / plotWidth
                        let fractionClamped = max(0, min(1, fraction))
                        let index = points.count == 1 ? 0 : Int(fractionClamped * CGFloat(points.count - 1))
                        let newIndex = min(max(index, 0), points.count - 1)
                        selectedPointIndex = newIndex
                        selectedPoint = points[newIndex]
                    }
                    .onEnded { _ in
                        selectedPointIndex = nil
                        selectedPoint = nil
                    }
            )
        }
        .frame(height: height)
            rangeCaptionView
        }
        .environment(\.locale, Locale(identifier: "fr_FR"))
        .modifier(ChartCardModifier(useCardStyle: useCardStyle))
    }

    /// Plage « Du … au … » + rappel du touch (option B).
    @ViewBuilder
    private var rangeCaptionView: some View {
        if showRangeCaption, showXAxis,
           let first = points.first?.date, let last = points.last?.date, points.count >= 2 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Du \(first, format: .dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR"))) au \(last, format: .dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder
    private var chartTooltipView: some View {
        if let ref = referenceTotal,
           let idx = selectedPointIndex,
           idx < points.count {
            let point = points[idx]
            let gain = ref - point.value
            let gainPct = point.value > 0 ? (gain / point.value) * 100 : nil
            VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(point.date, format: .dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "fr_FR")))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Valorisation : \(point.value.currencyFormatted)")
                    .font(.subheadline)
                    .fontWeight(.medium)
                HStack(spacing: 4) {
                    Image(systemName: gain >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2)
                    Text("Gain : \(gain >= 0 ? "+" : "")\(gain.currencyFormatted)")
                    if let pct = gainPct {
                        Text("(\(pct >= 0 ? "+" : "")\(String(format: "%.2f", pct)) %)")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .foregroundStyle(gain >= 0 ? .primary : AppDesign.brickRed)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                    .fill(AppDesign.cardBackground)
                    .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 2)
            )
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
        }
    }

    private var chartContent: some View {
        Chart {
            ForEach(points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Valeur", point.value)
                )
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: ChartStyle.lineWidth))
                .foregroundStyle(accentColor)

                AreaMark(
                    x: .value("Date", point.date),
                    y: .value("Valeur", point.value)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    .linearGradient(
                        colors: [
                            accentColor.opacity(0.4),
                            accentColor.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            if let idx = selectedPointIndex, idx < points.count {
                let point = points[idx]
                PointMark(
                    x: .value("Date", point.date),
                    y: .value("Valeur", point.value)
                )
                .symbolSize(80)
                .foregroundStyle(accentColor)
            }
        }
    }
}

/// Modifier optionnel : fond carte + bordure + ombre (comme PortfolioView).
private struct ChartCardModifier: ViewModifier {
    var useCardStyle: Bool

    func body(content: Content) -> some View {
        if useCardStyle {
            content
                .background(
                    RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                        .fill(AppDesign.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                        .stroke(AppDesign.cardBackground.opacity(0.6), lineWidth: 1)
                )
                .cardShadow()
        } else {
            content
        }
    }
}

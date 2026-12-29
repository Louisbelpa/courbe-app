import SwiftUI
import AVFoundation

// MARK: - AssistantWaveformView

struct AssistantWaveformView: View {
    var accentColor: Color
    var isActive: Bool
    var reduceMotion: Bool = false

    private let barCount = 26
    @State private var heights: [CGFloat] = Array(repeating: 4, count: 26)
    private let timer = Timer.publish(every: 0.09, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<barCount, id: \.self) { i in
                RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                    .fill(accentColor.opacity(isActive ? 0.85 : 0.3))
                    .frame(width: 3, height: heights[i])
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: heights[i])
            }
        }
        .frame(height: 36)
        .onReceive(timer) { _ in
            guard isActive, !reduceMotion else {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                    heights = Array(repeating: 4, count: barCount)
                }
                return
            }
            heights = (0..<barCount).map { _ in CGFloat.random(in: 4...32) }
        }
    }
}

// MARK: - CardPressStyle

struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - MiniSparklineView

struct MiniSparklineView: View {
    let values: [Double]
    var labels: [String]? = nil
    let accentColor: Color

    private let barSpacing: CGFloat = 4

    var body: some View {
        let maxVal = values.max() ?? 1
        let minVal = values.min() ?? 0
        let range = maxVal - minVal > 0 ? maxVal - minVal : 1
        let hasLabels = labels?.isEmpty == false && labels?.count == values.count

        GeometryReader { geo in
            // Hauteur réservée aux labels : 12pt si présents
            let labelHeight: CGFloat = hasLabels ? 14 : 0
            let barAreaHeight = geo.size.height - labelHeight
            let barWidth = max(6, (geo.size.width - CGFloat(values.count - 1) * barSpacing) / CGFloat(values.count))

            VStack(spacing: 2) {
                // Barres alignées en bas
                HStack(alignment: .bottom, spacing: barSpacing) {
                    ForEach(values.indices, id: \.self) { i in
                        let normalized = (values[i] - minVal) / range
                        let height = Swift.max(4, barAreaHeight * CGFloat(normalized))
                        let isLast = i == values.indices.last
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(isLast ? accentColor : accentColor.opacity(0.35))
                            .frame(width: barWidth, height: height)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)

                // Labels de période sous chaque barre
                if hasLabels, let labels {
                    HStack(spacing: barSpacing) {
                        ForEach(labels.indices, id: \.self) { i in
                            Text(labels[i])
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(i == labels.indices.last
                                    ? accentColor
                                    : AppDesign.captionColor)
                                .frame(width: barWidth)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

// MARK: - VoicePickerView

struct VoicePickerView: View {
    @Binding var selectedVoiceId: String
    let accentColor: Color
    @Environment(\.dismiss) private var dismiss
    @State private var previewSynthesizer = AVSpeechSynthesizer()

    private var frenchVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("fr") }
            .sorted { score($0) > score($1) }
    }

    private func score(_ v: AVSpeechSynthesisVoice) -> Int {
        var s = 0
        if v.language.lowercased() == "fr-fr" { s += 30 }
        if v.name.localizedCaseInsensitiveContains("siri") ||
           v.identifier.localizedCaseInsensitiveContains("siri") { s += 150 }
        switch v.quality {
        case .premium:  s += 100
        case .enhanced: s += 70
        default: break
        }
        if v.identifier.localizedCaseInsensitiveContains("compact") { s -= 120 }
        return s
    }

    private func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        if v.name.localizedCaseInsensitiveContains("siri") ||
           v.identifier.localizedCaseInsensitiveContains("siri") { return "Siri" }
        switch v.quality {
        case .premium:  return "Premium"
        case .enhanced: return "Améliorée"
        default: return v.identifier.contains("compact") ? "Compacte" : "Standard"
        }
    }

    private func qualityColor(_ v: AVSpeechSynthesisVoice) -> Color {
        if v.name.localizedCaseInsensitiveContains("siri") ||
           v.identifier.localizedCaseInsensitiveContains("siri") { return .purple }
        switch v.quality {
        case .premium:  return .orange
        case .enhanced: return accentColor
        default: return v.identifier.contains("compact") ? .secondary : .secondary
        }
    }

    private func preview(_ voice: AVSpeechSynthesisVoice) {
        if previewSynthesizer.isSpeaking { previewSynthesizer.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: "Bonjour. Voici un aperçu de la voix sélectionnée.")
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        u.prefersAssistiveTechnologySettings = false
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        previewSynthesizer.speak(u)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        selectedVoiceId = ""
                        HapticService.selection()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Automatique")
                                    .font(.system(.body, design: .rounded).weight(.medium))
                                    .foregroundStyle(AppDesign.titleColor)
                                Text("Meilleure voix disponible")
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                            Spacer()
                            if selectedVoiceId.isEmpty {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                Section("Voix françaises disponibles") {
                    ForEach(frenchVoices, id: \.identifier) { voice in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(voice.name)
                                    .font(.system(.body, design: .rounded).weight(.medium))
                                    .foregroundStyle(AppDesign.titleColor)
                                HStack(spacing: 6) {
                                    Text(qualityLabel(voice))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(qualityColor(voice))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(qualityColor(voice).opacity(0.12))
                                        .clipShape(Capsule())
                                    Text(voice.language.uppercased())
                                        .font(.caption2)
                                        .foregroundStyle(AppDesign.captionColor)
                                }
                            }
                            Spacer()
                            Button {
                                preview(voice)
                            } label: {
                                Image(systemName: "play.circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(accentColor.opacity(0.7))
                            }
                            .buttonStyle(.plain)
                            if selectedVoiceId == voice.identifier {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedVoiceId = voice.identifier
                            HapticService.selection()
                            preview(voice)
                        }
                    }
                }
            }
            .appListStyle()
            .navigationTitle("Voix de l'assistant")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(CurveDesign.isActive ? .white : accentColor)
                }
            }
        }
    }
}

// MARK: - AssistantRichContentView

struct AssistantRichContentView: View {
    let content: FinanceAssistantRichContent
    let accentColor: Color

    @ViewBuilder
    var body: some View {
        switch content {
        case .topMerchants(let items):
            TopMerchantsView(items: items, accentColor: accentColor)
        case .budgetProjection(let catName, let spent, let projected, let limit, let daysLeft):
            BudgetProjectionBarView(categoryName: catName, spent: spent,
                                    projected: projected, limit: limit,
                                    daysLeft: daysLeft, accentColor: accentColor)
        case .weekdayVsWeekend(let wdAvg, let weAvg, let wdTotal, let weTotal):
            WeekdayWeekendView(weekdayAvg: wdAvg, weekendAvg: weAvg,
                               weekdayTotal: wdTotal, weekendTotal: weTotal,
                               accentColor: accentColor)
        case .weeklyDigest(let income, let expenses, let net, let highlights):
            WeeklyDigestView(income: income, expenses: expenses, net: net,
                             highlights: highlights, accentColor: accentColor)
        case .bestCategory(let name, let saved, let pct):
            BestCategoryView(name: name, saved: saved, deltaPercent: pct, accentColor: accentColor)
        case .weekdayHeatmap(let amounts):
            WeekdayHeatmapView(amounts: amounts, accentColor: accentColor)
        case .cashFlow(let net, let income, let expenses):
            CashFlowView(net: net, income: income, expenses: expenses)
        case .anomaly(let merchant, let current, let avg, let pct):
            AnomalyBadgeView(merchant: merchant, currentAmount: current,
                             avgAmount: avg, increasePercent: pct, accentColor: accentColor)
        }
    }
}

// MARK: - TopMerchantsView

struct TopMerchantsView: View {
    let items: [(name: String, total: Double, count: Int)]
    let accentColor: Color
    private let medals = ["🥇", "🥈", "🥉"]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    // Initiale dans un cercle coloré
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.15))
                            .frame(width: 32, height: 32)
                        Text(items[i].name.prefix(1).uppercased())
                            .font(.system(.footnote, design: .rounded, weight: .bold))
                            .foregroundStyle(accentColor)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(items[i].name)
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .foregroundStyle(AppDesign.titleColor)
                        Text("\(items[i].count) visite\(items[i].count > 1 ? "s" : "")")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    Spacer()
                    Text(items[i].total.currencyFormatted)
                        .font(.system(.caption, design: .rounded).weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(i < medals.count ? medals[i] : "")
                        .font(.caption)
                }
                .padding(.vertical, 6)
                if i < items.count - 1 { Divider() }
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground).opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }
}

// MARK: - BudgetProjectionBarView

struct BudgetProjectionBarView: View {
    let categoryName: String
    let spent: Double
    let projected: Double
    let limit: Double
    let daysLeft: Int
    let accentColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(categoryName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(AppDesign.captionColor)
                Spacer()
                Text("J-\(daysLeft)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.orange)
            }
            GeometryReader { geo in
                let spentRatio = min(1.0, spent / limit)
                let projRatio  = min(1.0, projected / limit)
                ZStack(alignment: .leading) {
                    // Fond
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(Color(.systemFill))
                        .frame(height: 10)
                    // Projection (orange)
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(AppDesign.orange.opacity(0.35))
                        .frame(width: geo.size.width * CGFloat(projRatio), height: 10)
                    // Dépensé (accentColor)
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(accentColor)
                        .frame(width: geo.size.width * CGFloat(spentRatio), height: 10)
                }
            }
            .frame(height: 10)
            HStack {
                Text(spent.currencyFormatted + " dépensés")
                    .font(.caption2).foregroundStyle(AppDesign.captionColor)
                Spacer()
                Text("Limite " + limit.currencyFormatted)
                    .font(.caption2).foregroundStyle(AppDesign.captionColor)
            }
        }
        .padding(10)
        .background(AppDesign.orange.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius).stroke(AppDesign.orange.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - WeekdayWeekendView

struct WeekdayWeekendView: View {
    let weekdayAvg: Double
    let weekendAvg: Double
    let weekdayTotal: Double
    let weekendTotal: Double
    let accentColor: Color

    var body: some View {
        HStack(spacing: 10) {
            statCard(title: "Semaine", avg: weekdayAvg, total: weekdayTotal, color: accentColor)
            statCard(title: "Week-end", avg: weekendAvg, total: weekendTotal, color: .purple)
        }
    }

    private func statCard(title: String, avg: Double, total: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
            Text(avg.currencyFormatted)
                .font(.system(.callout, design: .rounded).weight(.bold))
                .foregroundStyle(AppDesign.titleColor)
            Text("/ jour · \(total.currencyFormatted) total")
                .font(.caption2)
                .foregroundStyle(AppDesign.captionColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }
}

// MARK: - WeeklyDigestView

struct WeeklyDigestView: View {
    let income: Double
    let expenses: Double
    let net: Double
    let highlights: [String]
    let accentColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            digestRow(label: "Revenus", amount: income, color: AppDesign.income)
            Divider().padding(.vertical, 4)
            digestRow(label: "Dépenses", amount: expenses, color: AppDesign.titleColor)
            Divider().padding(.vertical, 4)
            digestRow(label: "Net", amount: net, color: net >= 0 ? accentColor : AppDesign.brickRed, bold: true)
            if !highlights.isEmpty {
                Divider().padding(.vertical, 4)
                ForEach(highlights, id: \.self) { h in
                    Text("• \(h)")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground).opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }

    private func digestRow(label: String, amount: Double, color: Color, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(bold ? .caption.weight(.semibold) : .caption)
                .foregroundStyle(AppDesign.captionColor)
            Spacer()
            Text((amount >= 0 ? "+" : "") + amount.currencyFormatted)
                .font(.system(.caption, design: .rounded).weight(bold ? .bold : .medium).monospacedDigit())
                .foregroundStyle(color)
        }
    }
}

// MARK: - BestCategoryView

struct BestCategoryView: View {
    let name: String
    let saved: Double
    let deltaPercent: Int
    let accentColor: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppDesign.income)
                    .frame(width: 40, height: 40)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Text("-\(deltaPercent)% vs période précédente")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.income)
            }
            Spacer()
            Text("-\(saved.currencyFormatted)")
                .font(.system(.callout, design: .rounded).weight(.bold))
                .foregroundStyle(AppDesign.income)
        }
        .padding(10)
        .background(AppDesign.income.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }
}

// MARK: - WeekdayHeatmapView

struct WeekdayHeatmapView: View {
    let amounts: [Double]  // [Lun, Mar, Mer, Jeu, Ven, Sam, Dim]
    let accentColor: Color
    private let days = ["L", "M", "M", "J", "V", "S", "D"]

    var body: some View {
        let maxAmt = amounts.max() ?? 1
        HStack(spacing: 5) {
            ForEach(0..<7, id: \.self) { i in
                let ratio = maxAmt > 0 ? amounts[i] / maxAmt : 0
                let isMax = amounts[i] == maxAmt && maxAmt > 0
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(isMax ? accentColor : accentColor.opacity(0.15 + 0.6 * ratio))
                        .frame(height: 28)
                        .overlay {
                            if isMax {
                                RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                    .stroke(accentColor, lineWidth: 1.5)
                            }
                        }
                    Text(days[i])
                        .font(.caption2.weight(isMax ? .bold : .regular))
                        .foregroundStyle(isMax ? accentColor : AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemBackground).opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }
}

// MARK: - CashFlowView

struct CashFlowView: View {
    let net: Double
    let income: Double
    let expenses: Double

    var body: some View {
        let positive = net >= 0
        let netColor: Color = positive ? AppDesign.income : AppDesign.brickRed
        let bgColor: Color = positive ? AppDesign.income : AppDesign.brickRed
        VStack(spacing: 6) {
            Text((positive ? "+" : "") + net.currencyFormatted)
                .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(netColor)
            HStack(spacing: 16) {
                Label(income.currencyFormatted, systemImage: "arrow.down.circle.fill")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppDesign.income)
                Label(expenses.currencyFormatted, systemImage: "arrow.up.circle.fill")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(AppDesign.brickRed)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(bgColor.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius).stroke(bgColor.opacity(0.2), lineWidth: 1))
    }
}

// MARK: - AnomalyBadgeView

struct AnomalyBadgeView: View {
    let merchant: String
    let currentAmount: Double
    let avgAmount: Double
    let increasePercent: Int
    let accentColor: Color

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(AppDesign.orange.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(AppDesign.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(merchant)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Text("\(avgAmount.currencyFormatted) en moyenne")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Spacer()
            Text("+\(increasePercent)%")
                .font(.system(.callout, design: .rounded).weight(.bold))
                .foregroundStyle(AppDesign.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AppDesign.orange.opacity(0.12))
                .clipShape(Capsule())
        }
        .padding(10)
        .background(AppDesign.orange.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
        .overlay(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius).stroke(AppDesign.orange.opacity(0.2), lineWidth: 1))
    }
}

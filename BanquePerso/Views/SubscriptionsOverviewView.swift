import SwiftUI
import SwiftData

/// Coût annuel de chaque charge récurrente, hausses de tarif, doublons et abonnements qui semblent arrêtés.
struct SubscriptionsOverviewView: View {
    let accentTheme: AccentTheme

    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs
    @State private var overview: RecurringOverview?

    private var maskAmounts: Bool { prefs.maskAmounts }

    var body: some View {
        List {
            if let overview {
                let active = overview.charges.filter { !$0.isStopped }
                let stopped = overview.charges.filter(\.isStopped)
                Group {
                    if !CurveDesign.isActive { totalSection(active) }
                    checkSection(active: active, stopped: stopped)
                    if !active.isEmpty {
                        Section {
                            ForEach(active) { row($0) }
                        } header: {
                            settingsSectionHeader("Du plus cher au moins cher")
                        }
                    }
                    Section {
                        NavigationLink("Détecter d'autres charges") { RecurrenceDetectorView() }
                            .font(AppTypography.rowTitle)
                    } footer: {
                        Text("Seules les opérations marquées « récurrentes » sont comptées.")
                    }
                }
                .appRowBackground()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Coût annuel")
        .appPageHeader(reading, isMasked: maskAmounts)
        .task(id: appEventBus.transactionsChangedToken) {
            let loaded = await RecurringOverview.load(container: modelContext.container, profileId: profileManager.activeProfile.id)
            if !Task.isCancelled { overview = loaded }
        }
    }

    private var reading: CurveReading? {
        guard let active = overview?.charges.filter({ !$0.isStopped }) else { return nil }
        let yearly = active.reduce(0) { $0 + $1.annualCost }
        return CurveReading(label: "Tes charges sur un an", value: yearly.wholeEuros, figures: [
            CurveFigure(label: "Par mois", value: (yearly / 12).wholeEuros),
            CurveFigure(label: "Charges", value: "\(active.count)")
        ])
    }

    private func totalSection(_ active: [RecurringSeries]) -> some View {
        let yearly = active.reduce(0) { $0 + $1.annualCost }
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(active.count) charge(s) en cours")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                Text("\(yearly.currencyFormatted) par an")
                    .font(AppTypography.fontAmountMedium)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .blur(radius: maskAmounts ? 12 : 0)
                Text("soit \((yearly / 12).currencyFormatted) par mois")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 6 : 0)
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func checkSection(active: [RecurringSeries], stopped: [RecurringSeries]) -> some View {
        let sameName = Dictionary(grouping: active, by: \.labelKey).values.filter { $0.count > 1 }.sorted { $0[0].name < $1[0].name }
        let repeated = active.filter { $0.repeatedOn != nil }
        if !sameName.isEmpty || !repeated.isEmpty || !stopped.isEmpty {
            Section {
                ForEach(sameName, id: \.[0].id) { group in
                    note(
                        icon: "doc.on.doc.fill",
                        title: group[0].name,
                        text: "\(group.count) charges au même nom : \(group.map(\.amount.currencyFormatted).joined(separator: " et "))"
                    )
                }
                ForEach(repeated) { series in
                    note(icon: "doc.on.doc.fill", title: series.name, text: "Prélevé deux fois à quelques jours d'écart")
                }
                ForEach(stopped) { series in
                    HStack {
                        note(
                            icon: "pause.circle.fill",
                            title: series.name,
                            text: "Plus rien depuis le \(SmartAlert.dayLabel(series.lastDate)), semble arrêtée"
                        )
                        // La fin s'applique à toutes les charges de même nom et même fréquence.
                        if !active.contains(where: { $0.labelKey == series.labelKey && $0.frequency == series.frequency }) {
                            Button("Terminer") { markEnded(series) }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.borderless)
                                .tint(accentTheme.accent)
                        }
                    }
                }
            } header: {
                settingsSectionHeader("À vérifier")
            } footer: {
                if !stopped.isEmpty {
                    Text("« Terminer » retire la charge du solde après charges. Tu peux l'annuler dans Charges › Terminées.")
                }
            }
        }
    }

    private func note(icon: String, title: String, text: String) -> some View {
        HStack(spacing: 12) {
            rowIcon(icon, color: AppDesign.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                Text(text)
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ series: RecurringSeries) -> some View {
        HStack(spacing: 12) {
            rowIcon(series.icon, color: series.colorHex.flatMap { Color(hex: $0) } ?? accentTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(series.name)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                Text("\(series.amount.currencyFormatted) · \(series.frequency.label.lowercased())")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 6 : 0)
                if let increase = series.increase, let date = series.changeDate {
                    Label("+\(increase.currencyFormatted) depuis le \(SmartAlert.dayLabel(date))", systemImage: "arrow.up.right")
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.orange)
                        .blur(radius: maskAmounts ? 6 : 0)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(series.annualCost.currencyFormatted)
                    .font(AppTypography.rowAmount.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                    .blur(radius: maskAmounts ? 8 : 0)
                Text("par an")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
    }

    @ViewBuilder
    private func rowIcon(_ name: String, color: Color) -> some View {
        if CurveDesign.isActive {
            settingIcon(name, color: color)
        } else {
            Image(systemName: name).foregroundStyle(color).frame(width: 24)
        }
    }

    private func markEnded(_ series: RecurringSeries) {
        let id = series.id
        var descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { $0.id == id })
        descriptor.fetchLimit = 1
        guard let transaction = try? modelContext.fetch(descriptor).first else { return }
        HapticService.mediumTap()
        RecurrenceEndStore.setEndDate(series.lastDate, for: transaction, profileId: profileManager.activeProfile.id)
        appEventBus.emitTransactionsChanged()
    }
}

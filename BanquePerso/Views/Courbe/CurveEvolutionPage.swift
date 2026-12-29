import SwiftUI
import SwiftData

/// Évolution d'un placement ou de l'épargne : montant, courbe à parcourir au doigt et choix de la période.
struct CurveEvolutionPage<Content: View>: View {
    let title: String
    let label: String
    /// Valeur actuelle : toujours le dernier point de la courbe.
    let total: Double
    /// Historique de la période, du plus ancien au plus récent.
    let history: [EvolutionChartPoint]
    /// Évolution sur la période ; nil si elle n'est pas connue.
    let change: Double?
    var extraFigure: CurveFigure?
    /// Inutile pour un compte courant : son solde repart de presque rien chaque mois.
    var showsPercent = true
    let periods: [String]
    @Binding var period: String
    @ViewBuilder let content: () -> Content

    @State private var chosenDate: Date?
    @Environment(\.curveTone) private var inheritedTone
    @Environment(ProfilePreferences.self) private var prefs

    private var points: [EvolutionChartPoint] {
        let today = Calendar.current.startOfDay(for: Date())
        let past = history.filter { $0.date < today }
        // Une valeur par jour sur un an donnerait une courbe dentelée.
        let step = max(1, past.count / 48)
        return past.enumerated().filter { $0.offset % step == 0 }.map(\.element) + [EvolutionChartPoint(date: today, value: total)]
    }

    var body: some View {
        let points = self.points
        let selected = chosenDate.flatMap { date in points.firstIndex { $0.date == date } }
        CurvePage(
            title: title,
            tone: inheritedTone ?? .wealth(ThemeStore.current),
            reading: reading(points, selected: selected),
            values: [],
            isMasked: prefs.maskAmounts,
            trace: CurveTrace(
                values: points.count > 1 ? points.map(\.value) : [total, total],
                isSoftened: true,
                selected: points.count > 1 ? selected ?? points.count - 1 : 1,
                home: points.count > 1 ? points.count - 1 : nil,
                axis: points.count > 1 ? [
                    CurveAxisLabel(index: 0, text: CurveDates.dayShort(points[0].date)),
                    CurveAxisLabel(index: points.count - 1, text: "Aujourd’hui")
                ] : []
            ),
            onSelect: { index in
                guard points.count > 1, points.indices.contains(index) else { return }
                chosenDate = index == points.count - 1 ? nil : points[index].date
            }
        ) {
            if periods.count > 1 {
                CurveTabs(options: periods.map { (value: $0, title: Self.name($0)) }, selection: $period)
            }
            content()
        }
        .onChange(of: period) { chosenDate = nil }
    }

    private func reading(_ points: [EvolutionChartPoint], selected: Int?) -> CurveReading {
        if let selected {
            let point = points[selected]
            return CurveReading(
                label: "\(label), le \(CurveDates.short(point.date))",
                value: point.value.wholeEuros,
                figures: changeFigures("Depuis ce jour", change: total - point.value, total: total)
            )
        }
        let figures = change.map { changeFigures(Self.since(period), change: $0, total: total) } ?? []
        return CurveReading(label: label, value: total.currencyFormatted, figures: figures + (extraFigure.map { [$0] } ?? []))
    }

    private func changeFigures(_ label: String, change: Double, total: Double) -> [CurveFigure] {
        let start = total - change
        return [CurveFigure(label: label, value: CurveChange.amount(change))]
            + (showsPercent && start > 0 ? [CurveFigure(label: "Soit", value: CurveChange.percent(change / start))] : [])
    }

    private static func name(_ period: String) -> String {
        switch period {
        case "1d": "1 jour"
        case "1w": "1 semaine"
        case "1m": "1 mois"
        case "3m": "3 mois"
        case "1y": "1 an"
        default: "Tout"
        }
    }

    private static func since(_ period: String) -> String {
        period == "max" ? "Depuis le début" : "Sur \(name(period))"
    }
}

/// Évolution écrite avec son signe.
enum CurveChange {
    static func amount(_ value: Double) -> String { (value > 0 ? "+" : "") + value.wholeEuros }

    /// - Parameter value: 0,15 pour 15 %.
    static func percent(_ value: Double) -> String {
        (value * 100).formatted(
            .number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)).locale(Locale(identifier: "fr_FR"))
        ) + "\u{00A0}%"
    }
}

/// « Performances de la bourse », ouverte depuis Patrimoine, qui partage ses lignes déjà lues.
struct CurvePortfolioView: View {
    let profile: UserProfile
    @Bindable var portfolio: PortfolioViewModel

    @Query(sort: \PortfolioSnapshot.date) private var snapshots: [PortfolioSnapshot]
    @Query private var finaryAccounts: [FinaryAccount]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfilePreferences.self) private var prefs

    private var investments: [FinaryAccount] {
        finaryAccounts.filter { !$0.isHidden && $0.isInvestment }.sorted { $0.balance > $1.balance }
    }

    var body: some View {
        let investments = self.investments
        let total = investments.reduce(0) { $0 + $1.balance }
        let gains = investments.compactMap(\.upnl)
        CurveEvolutionPage(
            title: "Bourse",
            label: "Tes placements",
            total: total,
            history: portfolio.chartPoints(snapshots: snapshots).map { EvolutionChartPoint(date: $0.date, value: $0.value) },
            change: change(total),
            extraFigure: gains.isEmpty ? nil : CurveFigure(label: "Depuis l’achat", value: CurveChange.amount(gains.reduce(0, +))),
            periods: portfolio.visiblePeriods(snapshots: snapshots, finaryTotal: total).map(\.value),
            period: $portfolio.selectedPeriod
        ) {
            CurveCard {
                CurveCardTitle(text: "Comptes")
                ForEach(investments) { CurvePlacementRow(account: $0, total: total, portfolio: portfolio) }
            }
            if let error = portfolio.errorMessage {
                Text("Mise à jour impossible : \(error)")
                    .font(.footnote)
                    .foregroundStyle(CurvePalette.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .refreshable {
            guard FinaryAPIService.hasStoredToken else { return }
            portfolio.modelContext = modelContext
            await portfolio.refreshAll(accounts: accounts, snapshots: snapshots)
        }
        .task {
            portfolio.modelContext = modelContext
            portfolio.showKnownPositions(accounts: investments, profileId: profile.id)
            if portfolio.portfolioSummary == nil { await portfolio.loadPortfolioSummary() }
        }
        .onChange(of: portfolio.selectedPeriod) {
            // Le résumé de Finary ne vaut que pour sa période.
            portfolio.portfolioSummary = nil
            Task { await portfolio.loadPortfolioSummary() }
        }
    }

    private func change(_ total: Double) -> Double? {
        if let local = portfolio.localPeriodEvolution(snapshots: snapshots, finaryTotal: total) { return local }
        guard ["1d", "1w"].contains(portfolio.selectedPeriod) else { return nil }
        return portfolio.portfolioSummary?.investmentPeriodEvolution ?? portfolio.portfolioSummary?.periodEvolution
    }
}

/// Un compte de bourse : valeur, gain depuis l'achat et part du total.
struct CurvePlacementRow: View {
    let account: FinaryAccount
    let total: Double
    var portfolio: PortfolioViewModel?
    @Environment(ProfilePreferences.self) private var prefs

    var body: some View {
        if let portfolio {
            NavigationLink {
                FinaryAccountDetailView(
                    account: account,
                    positions: portfolio.finaryPositions[account.id] ?? [],
                    quantitiesSince: portfolio.quantitiesSince[account.id]
                )
                .toolbarVisibility(.visible, for: .navigationBar)
            } label: { row }
            .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var row: some View {
        CurveRow(
            title: account.name,
            detail: gain,
            value: account.balance.currencyFormatted,
            detailColor: (account.upnl ?? 0) < 0 ? CurvePalette.problem : CurvePalette.plus,
            isMasked: prefs.maskAmounts,
            share: total > 0 ? account.balance / total : nil,
            barColor: CurveTone.wealth(ThemeStore.current).fill
        )
    }

    private var gain: String? {
        guard let upnl = account.upnl, account.balance - upnl > 0 else { return nil }
        return "\(CurveChange.percent(upnl / (account.balance - upnl))) depuis l’achat"
    }
}

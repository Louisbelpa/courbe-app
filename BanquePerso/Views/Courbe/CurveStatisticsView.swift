import SwiftUI
import SwiftData

// Pages ouvertes depuis Analyse : statistiques sur plusieurs mois, bilan d'une année et évolution du solde.
// Toutes lisent `MonthAnalysis`, comme l'onglet Analyse : mêmes mois, mêmes montants.

/// Relit les mois quand une opération ou le solde change.
private struct MonthsKey: Equatable {
    let transactions: Int
    let balance: Double
}

/// Statistiques sur plusieurs mois : résumé, catégories et comparaison avec le mois précédent.
struct CurveStatisticsView: View {
    enum Tab: Hashable { case summary, categories, comparison }

    let profile: UserProfile

    @State private var tab: Tab
    @State private var span = 6
    @State private var months: [MonthAnalysis] = []
    @State private var isLoaded = false
    @State private var carryOvers: [CarryOver] = []
    @State private var openedCarryOver: Date?
    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]
    @Environment(\.curveTone) private var inheritedTone
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs

    /// Reste sur le compte la veille du salaire.
    private struct CarryOver: Identifiable {
        let start: Date
        let amount: Double
        let breakdown: DashboardCarryOverStore.Breakdown
        var id: Date { start }
    }

    init(profile: UserProfile, tab: Tab = .summary) {
        self.profile = profile
        _tab = State(initialValue: tab)
    }

    private var dashboard: DashboardViewModel { DashboardViewModel.retainedViewModel(forProfileId: profile.id) }
    private var isMasked: Bool { prefs.maskAmounts }
    private var shown: [MonthAnalysis] { Array(months.suffix(span)) }
    private var tone: CurveTone { inheritedTone ?? .analysis(ThemeStore.current) }

    var body: some View {
        CurvePage(
            title: "Statistiques",
            tone: tone,
            reading: reading,
            values: tab == .comparison ? months.last?.spentByDay ?? [] : shown.flatMap(\.balanceByDay),
            isSoftened: true,
            isMasked: isMasked
        ) {
            CurveTabs(options: [(Tab.summary, "Résumé"), (.categories, "Catégories"), (.comparison, "Comparer")], selection: $tab)
            if !isLoaded {
                ProgressView().padding(.top, 40)
            } else if months.isEmpty {
                Text("Pas encore d’opérations à analyser.")
                    .font(.subheadline)
                    .foregroundStyle(CurvePalette.dim)
                    .padding(.top, 40)
            } else {
                switch tab {
                case .summary: summary
                case .categories: categoriesList
                case .comparison: comparison
                }
            }
        }
        .onAppear { DashboardViewModel.loadIfNeeded(for: profile, profileManager: profileManager) }
        .task(id: MonthsKey(transactions: appEventBus.transactionsChangedToken, balance: dashboard.displayBalance)) { await load() }
    }

    private func load() async {
        let loaded = await MonthAnalysis.load(for: profile, profileManager: profileManager, balance: dashboard.displayBalance)
        guard !Task.isCancelled else { return }
        months = loaded
        isLoaded = true
        // L'historique du reste avant salaire n'est complété qu'ici, pas à chaque rafraîchissement de l'accueil.
        dashboard.refreshCarryOver(
            context: modelContext,
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profile),
            includeHistory: true
        )
        carryOvers = knownCarryOvers(loaded)
    }

    /// Seulement les mois calculés depuis un vrai relevé du solde : les valeurs reconstituées étaient trop souvent fausses.
    private func knownCarryOvers(_ months: [MonthAnalysis]) -> [CarryOver] {
        let amounts = DashboardCarryOverStore.history(for: profile.id)
        let details = DashboardCarryOverStore.breakdowns(for: profile.id)
        return months.reversed().compactMap { month in
            let start = Calendar.current.startOfDay(for: month.start)
            let key = String(Int(start.timeIntervalSince1970))
            guard let detail = details[key], detail.isEstimated == false, let amount = amounts[key] else { return nil }
            return CarryOver(start: start, amount: amount, breakdown: detail)
        }
    }

    // MARK: - En-tête

    private var duration: String { shown.count > 1 ? "sur \(shown.count) mois" : "ce mois-ci" }

    private var reading: CurveReading {
        let income = shown.reduce(0) { $0 + $1.income }
        let expenses = shown.reduce(0) { $0 + $1.expenses }
        switch tab {
        case .summary:
            return CurveReading(label: "Reste \(duration)", value: (income - expenses).wholeEuros, figures: [
                CurveFigure(label: "Reçu", value: income.wholeEuros),
                CurveFigure(label: "Dépensé", value: expenses.wholeEuros)
            ])
        case .categories:
            return CurveReading(label: "Dépensé \(duration)", value: expenses.wholeEuros, figures: [
                CurveFigure(label: "Par mois", value: MonthStatistics(shown).averageExpenses.wholeEuros)
            ])
        case .comparison:
            let spent = months.last?.expenses ?? 0
            let figures = sameDaySpending.map { [CurveFigure(label: "Un mois plus tôt, à la même date", value: $0.wholeEuros)] } ?? []
            return CurveReading(label: "Dépensé ce mois-ci", value: spent.wholeEuros, figures: figures)
        }
    }

    private var spanPicker: some View {
        Picker("Durée", selection: $span) {
            ForEach([3, 6, 12], id: \.self) { Text("\($0) mois").tag($0) }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Résumé

    @ViewBuilder
    private var summary: some View {
        let stats = MonthStatistics(shown)
        let goal = Double(profile.savingsGoalPercent) / 100
        spanPicker
        CurveCard {
            CurveCardTitle(text: "Reçu et dépensé")
            MonthBars(months: shown, isMasked: isMasked)
        }
        CurveCard {
            CurveCardTitle(text: "En moyenne par mois")
            CurveRow(title: "Reçu", value: stats.averageIncome.wholeEuros, valueColor: CurvePalette.plus, isMasked: isMasked)
            CurveRow(title: "Dépensé", value: stats.averageExpenses.wholeEuros, isMasked: isMasked)
            if profile.showEpargne {
                CurveRow(
                    title: "Mis de côté",
                    detail: goal > 0 ? "\(percent(stats.savingsRate)) du salaire, objectif \(percent(goal))" : "\(percent(stats.savingsRate)) du salaire",
                    value: stats.averageSavings.wholeEuros,
                    isMasked: isMasked,
                    share: goal > 0 ? stats.savingsRate / goal : nil,
                    barColor: CurvePalette.plus
                )
            }
        }
        if !carryOvers.isEmpty {
            CurveCard {
                CurveCardTitle(text: "Reste avant chaque salaire")
                ForEach(carryOvers) { carryOverRow($0) }
            }
        }
    }

    private func carryOverRow(_ item: CarryOver) -> some View {
        VStack(spacing: 0) {
            Button {
                HapticService.selection()
                withAnimation(AppMotion.easeShort) { openedCarryOver = openedCarryOver == item.start ? nil : item.start }
            } label: {
                CurveRow(
                    title: CurveDates.monthYear(item.start).capitalizedFirst,
                    value: item.amount.wholeEuros,
                    valueColor: item.amount < 0 ? CurvePalette.problem : CurvePalette.ink,
                    isMasked: isMasked
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("Montre le calcul")
            FoldReveal(isOpen: openedCarryOver == item.start) { carryOverDetail(item) }
        }
    }

    private func carryOverDetail(_ item: CarryOver) -> some View {
        let detail = item.breakdown
        let isAfterSalary = Calendar.current.startOfDay(for: detail.anchorDate ?? detail.computedAt)
            >= Calendar.current.startOfDay(for: detail.salaryDate ?? item.start)
        return VStack(spacing: 6) {
            detailLine("Solde relevé le \(CurveDates.short(detail.anchorDate ?? detail.computedAt))", detail.balanceAtComputation)
            if abs(detail.netSinceStart) >= 0.005 {
                detailLine(isAfterSalary ? "Opérations depuis le salaire" : "Opérations jusqu’au salaire", -detail.netSinceStart, isSigned: true)
            }
        }
        .font(.footnote)
        .foregroundStyle(CurvePalette.dim)
        .padding(.bottom, 10)
    }

    private func detailLine(_ title: String, _ amount: Double, isSigned: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Text(isSigned ? amount.signedCurrencyFormatted : amount.currencyFormatted)
                .monospacedDigit()
                .blur(radius: isMasked ? 6 : 0)
        }
    }

    // MARK: - Catégories

    @ViewBuilder
    private var categoriesList: some View {
        spanPicker
        CurveCategoryCard(title: "Dépenses par catégorie", months: shown, when: duration, tone: tone)
        CurveCard {
            CurveCardTitle(text: "Mois par mois")
            ForEach(MonthStatistics.totals(shown).prefix(5), id: \.name) { item in
                CategoryBars(
                    name: item.name,
                    color: categories.first { $0.name == item.name }?.color ?? CurvePalette.ink,
                    months: shown,
                    isMasked: isMasked
                )
            }
        }
    }

    // MARK: - Comparer

    private var previous: MonthAnalysis? { months.count > 1 ? months[months.count - 2] : nil }

    /// Comparer un mois entamé à un mois entier donnerait toujours une forte baisse : même nombre de jours des deux côtés.
    private var sameDaySpending: Double? {
        guard let current = months.last, let previous, !previous.spentByDay.isEmpty else { return nil }
        return previous.spentByDay[min(current.spentByDay.count, previous.spentByDay.count) - 1]
    }

    @ViewBuilder
    private var comparison: some View {
        if let current = months.last, let previous, let sameDaySpending {
            let name = CurveDates.month(previous.start)
            let change = current.expenses - sameDaySpending
            CurveCard {
                CurveRow(
                    title: abs(change) < 1 ? "Autant que le mois dernier" : change > 0 ? "Plus que le mois dernier" : "Moins que le mois dernier",
                    detail: "À la même date",
                    value: CurveChange.amount(change),
                    valueColor: change > 0 ? CurvePalette.ink : CurvePalette.plus,
                    isMasked: isMasked
                )
                CurveRow(title: "\(name.capitalizedFirst) en entier", value: previous.expenses.wholeEuros, isMasked: isMasked)
            }
            CurveCard {
                CurveCardTitle(text: "Par catégorie")
                ForEach(current.categories.sorted { $0.amount > $1.amount }, id: \.name) { item in
                    let before = previous.categories.first { $0.name == item.name }?.amount ?? 0
                    let category = categories.first { $0.name == item.name }
                    CurveRow(
                        title: item.name,
                        detail: isMasked ? nil : before > 0 ? "\(before.wholeEuros) en \(name) en entier" : "Rien en \(name)",
                        value: item.amount.wholeEuros,
                        isMasked: isMasked,
                        icon: category?.icon ?? "tag",
                        iconColor: category?.color ?? CurvePalette.dim
                    )
                }
            }
        } else {
            Text("Il faut au moins deux mois d’opérations.")
                .font(.subheadline)
                .foregroundStyle(CurvePalette.dim)
                .padding(.top, 40)
        }
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
}

/// Dépenses par catégorie, chacune ouvrant ses opérations.
private struct CurveCategoryCard: View {
    let title: String
    let months: [MonthAnalysis]
    /// « en 2026 », « sur 6 mois »
    let when: String
    let tone: CurveTone
    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]
    @Environment(ProfilePreferences.self) private var prefs

    var body: some View {
        let totals = MonthStatistics.totals(months)
        let sum = max(1, totals.reduce(0) { $0 + $1.amount })
        CurveCard {
            CurveCardTitle(text: title)
            ForEach(totals, id: \.name) { item in
                let category = categories.first { $0.name == item.name }
                let row = CurveRow(
                    title: item.name,
                    detail: "\(Int((item.amount / sum * 100).rounded())) % du total",
                    value: item.amount.wholeEuros,
                    isMasked: prefs.maskAmounts,
                    share: item.amount / sum,
                    barColor: category?.color ?? CurvePalette.ink,
                    icon: category?.icon ?? "tag",
                    iconColor: category?.color ?? CurvePalette.dim
                )
                if let category {
                    NavigationLink {
                        CurveOperationsView(
                            title: category.name, when: when, scope: .category(category.id),
                            start: months.first?.start ?? .distantPast, end: months.last?.end ?? .distantFuture, tone: tone
                        )
                    } label: { row }
                    .buttonStyle(.plain)
                } else {
                    row
                }
            }
        }
    }
}

/// Une barre par mois pour une catégorie.
private struct CategoryBars: View {
    let name: String
    let color: Color
    let months: [MonthAnalysis]
    let isMasked: Bool

    var body: some View {
        let amounts = months.map { month in month.categories.filter { $0.name == name }.reduce(0) { $0 + $1.amount } }
        let top = max(1, amounts.max() ?? 1)
        let average = amounts.reduce(0, +) / Double(max(1, amounts.count))
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(name).font(.body.weight(.medium)).foregroundStyle(CurvePalette.ink)
                Spacer(minLength: 8)
                Text("\(average.wholeEuros) par mois")
                    .font(.footnote)
                    .foregroundStyle(CurvePalette.dim)
                    .blur(radius: isMasked ? 6 : 0)
            }
            .lineLimit(1)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(zip(months, amounts)), id: \.0.id) { month, amount in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(color)
                            .frame(height: max(3, 44 * amount / top))
                        Text(CurveDates.monthShort(month.start).prefix(1).uppercased())
                            .font(.caption2)
                            .foregroundStyle(CurvePalette.dim)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 64, alignment: .bottom)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(isMasked ? "Montants masqués" : "\(average.wholeEuros) par mois en moyenne")
    }
}

// MARK: - Bilan d'une année

/// Bilan annuel : la courbe a un point par mois ; en choisir un montre son détail.
struct CurveYearView: View {
    let profile: UserProfile

    @State private var year: Int
    @State private var months: [MonthAnalysis] = []
    @State private var isLoaded = false
    @State private var chosen: Int?
    @Query(sort: \EpargneSnapshot.date) private var savings: [EpargneSnapshot]
    @Environment(\.curveTone) private var inheritedTone
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs

    init(profile: UserProfile, year: Int) {
        self.profile = profile
        _year = State(initialValue: year)
    }

    private var isMasked: Bool { prefs.maskAmounts }
    private var tone: CurveTone { inheritedTone ?? .analysis(ThemeStore.current) }

    private static func year(_ month: MonthAnalysis) -> Int { Calendar.current.component(.year, from: month.start) }

    var body: some View {
        let shown = months.filter { Self.year($0) == year }
        let selected = chosen.flatMap { shown.indices.contains($0) ? shown[$0] : nil }
        let summarized = selected.map { [$0] } ?? shown
        let when = selected.map { "en \(CurveDates.month($0.start))" } ?? "en \(String(year))"
        CurvePage(
            title: "Bilan \(String(year))",
            tone: tone,
            reading: reading(summarized, when: when),
            values: [],
            isMasked: isMasked,
            trace: trace(shown),
            onSelect: { chosen = $0 == chosen ? nil : $0 }
        ) {
            let years = Set(months.map(Self.year)).union([year]).sorted(by: >)
            if years.count > 1 {
                CurveTabs(options: years.map { ($0, String($0)) }, selection: $year)
            }
            if !isLoaded {
                ProgressView().padding(.top, 40)
            } else if shown.isEmpty {
                Text("Aucune opération en \(String(year)).")
                    .font(.subheadline)
                    .foregroundStyle(CurvePalette.dim)
                    .padding(.top, 40)
            } else {
                if chosen != nil {
                    Button { chosen = nil } label: { CurveChip(title: "Toute l’année", icon: "arrow.uturn.backward") }
                        .buttonStyle(.plain)
                }
                CurveCategoryCard(title: "Dépenses par catégorie", months: summarized, when: when, tone: tone)
                CurveCard {
                    CurveCardTitle(text: "Reçu et dépensé")
                    MonthBars(months: shown, isMasked: isMasked)
                }
                savingsCard(shown)
            }
        }
        .onChange(of: year) { chosen = nil }
        .task(id: appEventBus.transactionsChangedToken) {
            let balance = DashboardViewModel.retainedViewModel(forProfileId: profile.id).displayBalance
            let loaded = await MonthAnalysis.load(for: profile, profileManager: profileManager, balance: balance)
            guard !Task.isCancelled else { return }
            months = loaded
            isLoaded = true
        }
    }

    private func trace(_ shown: [MonthAnalysis]) -> CurveTrace {
        let values = shown.map(\.rest)
        guard values.count > 1, let first = shown.first, let last = shown.last else {
            return CurveTrace(values: [values.first ?? 0, values.first ?? 0])
        }
        return CurveTrace(
            values: values,
            selected: chosen,
            axis: [
                CurveAxisLabel(index: 0, text: CurveDates.monthShort(first.start).capitalizedFirst),
                CurveAxisLabel(index: values.count - 1, text: CurveDates.monthShort(last.start).capitalizedFirst)
            ]
        )
    }

    private func reading(_ months: [MonthAnalysis], when: String) -> CurveReading {
        let income = months.reduce(0) { $0 + $1.income }
        let expenses = months.reduce(0) { $0 + $1.expenses }
        var figures = [
            CurveFigure(label: "Reçu", value: income.wholeEuros),
            CurveFigure(label: "Dépensé", value: expenses.wholeEuros)
        ]
        if profile.showEpargne {
            figures.append(CurveFigure(label: "Mis de côté", value: months.reduce(0) { $0 + $1.savings }.wholeEuros))
        }
        return CurveReading(label: "Reste \(when)", value: (income - expenses).wholeEuros, figures: figures)
    }

    /// Épargne connue à la fin de chaque mois.
    @ViewBuilder
    private func savingsCard(_ shown: [MonthAnalysis]) -> some View {
        let known = shown.reversed().compactMap { month in
            savings.last { $0.date >= month.start && $0.date < month.end }.map { (month: month, total: $0.total) }
        }
        if profile.showEpargne, !known.isEmpty {
            CurveFold(title: "Épargne à la fin du mois", trailing: known.first?.total.wholeEuros, isMasked: isMasked) {
                VStack(spacing: 0) {
                    ForEach(known, id: \.month.id) { item in
                        CurveRow(title: CurveDates.month(item.month.start).capitalizedFirst, value: item.total.wholeEuros, isMasked: isMasked)
                    }
                }
            }
        }
    }
}

// MARK: - Évolution du solde

/// Solde des comptes courants sur plusieurs mois, à parcourir au doigt.
struct CurveBalanceView: View {
    let profile: UserProfile

    @State private var days: [EvolutionChartPoint] = []
    @State private var period = "3m"
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs

    private var dashboard: DashboardViewModel { DashboardViewModel.retainedViewModel(forProfileId: profile.id) }

    private var history: [EvolutionChartPoint] {
        let length = ["1m": 30, "3m": 90, "1y": 365][period]
        guard let length, let start = Calendar.current.date(byAdding: .day, value: -length, to: Date()) else { return days }
        return days.filter { $0.date >= start }
    }

    var body: some View {
        let history = self.history
        CurveEvolutionPage(
            title: "Évolution du solde",
            label: "Comptes courants",
            total: dashboard.displayBalance,
            history: history,
            change: history.first.map { dashboard.displayBalance - $0.value },
            showsPercent: false,
            periods: ["1m", "3m", "1y", "max"],
            period: $period
        ) {
            if let low = history.min(by: { $0.value < $1.value }), let high = history.max(by: { $0.value < $1.value }) {
                CurveCard {
                    row("Le plus haut", high)
                    row("Le plus bas", low)
                }
            }
        }
        .onAppear { DashboardViewModel.loadIfNeeded(for: profile, profileManager: profileManager) }
        .task(id: MonthsKey(transactions: appEventBus.transactionsChangedToken, balance: dashboard.displayBalance)) {
            let months = await MonthAnalysis.load(for: profile, profileManager: profileManager, balance: dashboard.displayBalance)
            guard !Task.isCancelled else { return }
            days = months.flatMap { month in
                month.balanceByDay.enumerated().map { EvolutionChartPoint(date: month.date($0.offset), value: $0.element) }
            }
        }
    }

    private func row(_ title: String, _ point: EvolutionChartPoint) -> some View {
        CurveRow(
            title: title,
            detail: "Le \(CurveDates.short(point.date))",
            value: point.value.wholeEuros,
            valueColor: point.value < 0 ? CurvePalette.problem : CurvePalette.ink,
            isMasked: prefs.maskAmounts
        )
    }
}

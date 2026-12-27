import SwiftUI
import SwiftData

/// Écran « Analyse » : la courbe suit un mois, jour par jour ; le mois se choisit sous les montants.
/// Le bilan annuel suit une année, mois par mois.
struct CurveAnalysisView: View {
    let profile: UserProfile
    let theme: AccentTheme

    private enum Tab: Hashable, CaseIterable {
        case expenses, incomes, statistics, advanced, year

        var title: String {
            switch self {
            case .expenses: return "Dépenses"
            case .incomes: return "Revenus"
            case .statistics: return "Statistiques"
            case .advanced: return "Avancé"
            case .year: return "Bilan annuel"
            }
        }
    }

    private struct LoadKey: Equatable {
        let transactions: Int
        let balance: Double
        let lastSync: Date?
        let isReady: Bool
    }

    private struct OperationsPage: Identifiable, Hashable {
        let id = UUID()
        let title: String
        let when: String
        let scope: CurveOperationsView.Scope
        let start: Date
        let end: Date
        var showsIncomes = false

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private struct ListKey: Hashable {
        let tab: Tab
        let month: Date?
        let span: Int
    }

    @State private var months: [MonthAnalysis] = []
    @State private var isLoaded = false
    @State private var tab: Tab = .expenses
    /// Début du mois choisi (nil : mois en cours).
    @State private var chosenMonth: Date?
    /// Point choisi sur la courbe : un jour du mois, ou un mois de l'année pour le bilan (nil : tout).
    @State private var chosenPoint: Int?
    @State private var span = 12
    @State private var year = Calendar.current.component(.year, from: Date())

    #if DEBUG
    @State private var wantedMonth = 0
    #endif

    /// Opérations ouvertes depuis une ligne.
    @State private var page: OperationsPage?

    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]
    @Environment(ProfileManager.self) private var profileManager
    @Environment(NavigationState.self) private var navigationState
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs

    private var dashboard: DashboardViewModel { DashboardViewModel.retainedViewModel(forProfileId: profile.id) }
    private var isMasked: Bool { prefs.maskAmounts }
    private var goal: Double { Double(profile.savingsGoalPercent) / 100 }

    var body: some View {
        CurveScreen(
            tab: CurveTab.analysis,
            tone: .analysis(theme),
            reading: reading,
            trace: trace,
            isMasked: isMasked,
            isBusy: !isLoaded,
            listKey: AnyHashable(ListKey(tab: tab, month: selected?.start, span: span)),
            onSelect: { index in
                chosenPoint = index == trace.values.count - 1 && tab != .year ? nil : index
            },
            onReset: chosenPoint == nil ? nil : { chosenPoint = nil },
            resetTitle: tab == .year ? "Toute l’année" : "Tout le mois",
            periods: periods
        ) {
            LazyVStack(spacing: 8, pinnedViews: [.sectionHeaders]) {
                Section {
                    // Un seul bloc : la pile paresseuse laissait parfois une ancienne ligne à l'écran.
                    VStack(spacing: CurvePalette.cardSpacing) { tabContent }
                } header: {
                    CurveTabs(options: Tab.allCases.map { ($0, $0.title) }, selection: $tab)
                }
            }
        }
        .navigationDestination(item: $page) { page in
            CurveOperationsView(
                title: page.title, when: page.when, scope: page.scope,
                start: page.start, end: page.end, tone: .analysis(theme), showsIncomes: page.showsIncomes
            )
        }
        .openForScreenshots { if let first = categories.first(where: { $0.name == summarized.first?.categories.first?.name }) { open(first) } }
        .onAppear {
            DashboardViewModel.loadIfNeeded(for: profile, profileManager: profileManager)
            openRequestedTab()
            #if DEBUG
            // Captures d'écran automatiques : ouvrir directement un onglet.
            let wanted = UserDefaults.standard.integer(forKey: "courbeOnglet")
            if Tab.allCases.indices.contains(wanted), wanted > 0 { tab = Tab.allCases[wanted] }
            wantedMonth = UserDefaults.standard.integer(forKey: "courbeMois")
            #endif
        }
        .onChange(of: navigationState.pendingAnalyseSubTab) { openRequestedTab() }
        .onChange(of: tab) { chosenPoint = nil }
        .task(id: LoadKey(
            transactions: appEventBus.transactionsChangedToken,
            balance: dashboard.displayBalance,
            lastSync: dashboard.lastSyncDate,
            isReady: dashboard.dashboardContentVisible
        )) { await load() }
    }

    private func openRequestedTab() {
        guard let requested = navigationState.pendingAnalyseSubTab else { return }
        tab = requested == .revenus ? .incomes : .expenses
        navigationState.pendingAnalyseSubTab = nil
    }

    private func load() async {
        // Regrouper les changements d'une même synchro.
        if isLoaded { try? await Task.sleep(for: .milliseconds(600)) }
        guard !Task.isCancelled else { return }
        let source = profileManager.salaryPeriodDetectionProfile(for: profile)
        let salaryDay = profileManager.effectiveSalaryDay(for: profile)
        let dates = SalaryDetection.monthPeriodStartDates(
            from: profileManager.containerFor(source).mainContext,
            salaryDay: salaryDay,
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profile)
        )
        let loaded = await MonthAnalysis.load(
            container: profileManager.containerFor(profile),
            ranges: MonthAnalysis.ranges(salaryDates: dates, salaryDay: salaryDay, count: 36),
            currentBalance: dashboard.displayBalance
        )
        guard !Task.isCancelled else { return }
        // Un jour de plus ou un mois de moins : le point choisi ne désigne plus la même date.
        if loaded.last?.start != months.last?.start { chosenPoint = nil }
        months = loaded
        isLoaded = true
        #if DEBUG
        if wantedMonth > 0, months.count > wantedMonth { chosenMonth = months[months.count - 1 - wantedMonth].start }
        #endif
    }

    // MARK: - Mois affichés

    private var currentIndex: Int? {
        chosenMonth.flatMap { chosen in months.firstIndex { $0.start == chosen } } ?? months.indices.last
    }

    private var current: MonthAnalysis? { currentIndex.map { months[$0] } }

    private var yearMonths: [MonthAnalysis] {
        months.filter { Calendar.current.component(.year, from: $0.start) == year }
    }

    /// Mois comparés dans les listes : l'année du bilan, sinon les derniers jusqu'au mois choisi.
    private var shown: [MonthAnalysis] {
        if tab == .year { return yearMonths }
        guard let currentIndex else { return [] }
        return Array(months[...currentIndex].suffix(tab == .statistics ? span : 13))
    }

    /// Mois dont la liste montre le détail (nil : toute l'année).
    private var selected: MonthAnalysis? {
        guard tab == .year else { return current }
        return chosenPoint.flatMap { yearMonths.indices.contains($0) ? yearMonths[$0] : nil }
    }

    private var summarized: [MonthAnalysis] { selected.map { [$0] } ?? shown }

    private var periods: CurvePeriods? {
        if tab == .year {
            let years = Set(months.map { Calendar.current.component(.year, from: $0.start) }).union([year]).sorted(by: >)
            return CurvePeriods(titles: years.map { String($0) }, selected: years.firstIndex(of: year) ?? 0) { index in
                chosenPoint = nil
                year = years[index]
            }
        }
        guard let currentIndex else { return nil }
        let last = months.count - 1
        return CurvePeriods(titles: months.reversed().map { name($0).capitalizedFirst }, selected: last - currentIndex) { index in
            chosenPoint = nil
            chosenMonth = index == 0 ? nil : months[last - index].start
        }
    }

    /// Valeurs de la courbe : une par jour du mois, ou une par mois de l'année.
    private var values: [Double] {
        if tab == .year { return yearMonths.map(\.savings) }
        guard let current else { return [] }
        switch tab {
        case .expenses: return current.spentByDay
        case .incomes: return current.receivedByDay
        case .statistics: return zip(current.receivedByDay, current.spentByDay).map { $0 - $1 }
        case .advanced, .year: return current.balanceByDay
        }
    }

    private var trace: CurveTrace {
        let values = self.values
        guard values.count > 1 else { return CurveTrace(values: [values.first ?? 0, values.first ?? 0]) }
        return CurveTrace(
            values: values,
            isSoftened: tab != .year,
            selected: tab == .year ? chosenPoint : chosenPoint ?? values.count - 1,
            home: tab == .year ? nil : values.count - 1,
            reference: (values.min() ?? 0) < 0 ? 0 : nil,
            axis: axis(values.count)
        )
    }

    private func axis(_ count: Int) -> [CurveAxisLabel] {
        if tab == .year {
            guard let first = yearMonths.first, let last = yearMonths.last else { return [] }
            return [
                CurveAxisLabel(index: 0, text: CurveDates.monthShort(first.start).capitalizedFirst),
                CurveAxisLabel(index: count - 1, text: CurveDates.monthShort(last.start).capitalizedFirst)
            ]
        }
        guard let current else { return [] }
        let isRunning = current.start == months.last?.start
        return [
            CurveAxisLabel(index: 0, text: CurveDates.dayShort(current.date(0))),
            CurveAxisLabel(index: count - 1, text: isRunning ? "Aujourd’hui" : CurveDates.dayShort(current.date(count - 1)))
        ]
    }

    private func name(_ month: MonthAnalysis) -> String {
        let isThisYear = Calendar.current.isDate(month.start, equalTo: Date(), toGranularity: .year)
        return isThisYear ? CurveDates.month(month.start) : CurveDates.monthYear(month.start)
    }

    /// « en décembre », « en 2026 »
    private var when: String { "en \(selected.map(name) ?? String(year))" }

    // MARK: - En-tête

    private var reading: CurveReading {
        if tab != .year, let current, let day = chosenPoint, current.spentByDay.indices.contains(day) {
            return dayReading(day, in: current)
        }
        let income = summarized.reduce(0) { $0 + $1.income }
        let expenses = summarized.reduce(0) { $0 + $1.expenses }
        let received = CurveFigure(label: "Reçu", value: income.wholeEuros)
        let spent = CurveFigure(label: "Dépensé", value: expenses.wholeEuros)
        let rest = CurveFigure(label: "Reste", value: (income - expenses).wholeEuros)
        switch tab {
        case .expenses:
            let average = CurveFigure(label: "Moyenne", value: MonthStatistics(shown).averageExpenses.wholeEuros)
            return CurveReading(label: "Dépensé \(when)", value: expenses.currencyFormatted, figures: [average])
        case .incomes:
            let average = CurveFigure(label: "Moyenne", value: MonthStatistics(shown).averageIncome.wholeEuros)
            return CurveReading(label: "Reçu \(when)", value: income.currencyFormatted, figures: [average])
        case .statistics:
            let rate = CurveFigure(label: "Épargné", value: percent(current?.savingsRate ?? 0))
            return CurveReading(label: "Reste \(when)", value: (income - expenses).wholeEuros, figures: [received, spent, rate])
        case .advanced:
            let isLast = current?.start == months.last?.start
            return CurveReading(
                label: isLast ? "Solde aujourd’hui" : "Solde fin \(current.map(name) ?? "")",
                value: (values.last ?? 0).wholeEuros,
                figures: [
                    CurveFigure(label: "Plus bas", value: (values.min() ?? 0).wholeEuros),
                    CurveFigure(label: "Plus haut", value: (values.max() ?? 0).wholeEuros)
                ]
            )
        case .year:
            let savings = summarized.reduce(0) { $0 + $1.savings }
            return CurveReading(label: "Mis de côté \(when)", value: savings.wholeEuros, figures: [received, spent, rest])
        }
    }

    /// Un jour choisi sur la courbe.
    private func dayReading(_ day: Int, in month: MonthAnalysis) -> CurveReading {
        func thatDay(_ totals: [Double]) -> String { (totals[day] - (day > 0 ? totals[day - 1] : 0)).wholeEuros }
        let date = CurveDates.short(month.date(day))
        let value = values[day].wholeEuros
        switch tab {
        case .expenses, .incomes:
            let isExpenses = tab == .expenses
            return CurveReading(label: "\(isExpenses ? "Dépensé" : "Reçu") jusqu’au \(date)", value: value, figures: [
                CurveFigure(label: "Ce jour-là", value: thatDay(values)),
                CurveFigure(label: "Sur le mois", value: (values.last ?? 0).wholeEuros)
            ])
        case .statistics:
            return CurveReading(label: "Reste au \(date)", value: value, figures: [
                CurveFigure(label: "Reçu", value: month.receivedByDay[day].wholeEuros),
                CurveFigure(label: "Dépensé", value: month.spentByDay[day].wholeEuros)
            ])
        case .advanced, .year:
            return CurveReading(label: "Solde au \(date)", value: value, figures: [
                CurveFigure(label: "Reçu ce jour-là", value: thatDay(month.receivedByDay)),
                CurveFigure(label: "Dépensé", value: thatDay(month.spentByDay))
            ])
        }
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }

    // MARK: - Listes

    @ViewBuilder
    private var tabContent: some View {
        if !isLoaded {
            ProgressView().padding(.top, 40)
        } else if months.isEmpty {
            Text("Pas encore d’opérations à analyser.")
                .font(.subheadline)
                .foregroundStyle(CurvePalette.dim)
                .padding(.top, 40)
        } else {
            switch tab {
            case .expenses: expensesList
            case .incomes: incomesList
            case .statistics: statisticsList
            case .advanced: advancedList
            case .year: yearList
            }
        }
    }

    @ViewBuilder
    private var expensesList: some View {
        let totals = MonthStatistics.totals(summarized)
        let sum = max(1, summarized.reduce(0) { $0 + $1.expenses })
        let usual = Dictionary(uniqueKeysWithValues: MonthStatistics(previousMonths).categories.map { ($0.name, $0.amount) })
        let shares: [(Double, Color)] = totals.map { item in
            let category = categories.first { $0.name == item.name }
            return (item.amount / sum, category?.color ?? CurvePalette.dim)
        }
        CurveCard {
            CurveCardTitle(text: "Par catégorie")
            CurveShareBar(parts: shares)
            .padding(.vertical, 6)
            ForEach(totals, id: \.name) { item in
                let category = categories.first { $0.name == item.name }
                let budget = category?.budgetAmount.flatMap { $0 > 0 ? $0 : nil }
                let isOver = budget.map { item.amount > $0 } ?? false
                Button { open(category) } label: {
                    CurveRow(
                        title: item.name,
                        detail: detail(amount: item.amount, budget: budget, usual: usual[item.name], total: sum),
                        value: item.amount.wholeEuros,
                        detailColor: isOver ? CurvePalette.problem : CurvePalette.dim,
                        isMasked: isMasked,
                        showsChevron: category != nil,
                        icon: category?.icon ?? "tag",
                        iconColor: category?.color ?? CurvePalette.dim
                    )
                }
                .buttonStyle(.plain)
                .disabled(category == nil)
            }
        }
        CurveCard { allOperationsButton }
    }

    /// Mois terminés qui précèdent celui affiché : de quoi dire ce qui est habituel.
    private var previousMonths: [MonthAnalysis] {
        guard let currentIndex else { return [] }
        return Array(months[..<currentIndex].suffix(6))
    }

    private func detail(amount: Double, budget: Double?, usual: Double?, total: Double) -> String {
        if isMasked { return percent(amount / total) + " du total" }
        if let budget {
            return amount > budget
                ? "Budget de \(budget.wholeEuros) dépassé de \((amount - budget).wholeEuros)"
                : "Reste \((budget - amount).wholeEuros) sur \(budget.wholeEuros)"
        }
        if let usual, usual >= 1 { return "\(usual.wholeEuros) d’habitude" }
        return percent(amount / total) + " du total"
    }

    @ViewBuilder
    private var incomesList: some View {
        let sums = Dictionary(grouping: summarized.flatMap(\.incomes), by: \.source)
            .map { (source: $0.key, amount: $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.amount > $1.amount }
        let sum = max(1, sums.reduce(0) { $0 + $1.amount })
        CurveCard {
            CurveCardTitle(text: "Par source")
            ForEach(sums, id: \.source) { item in
                Button { open(.source(item.source), title: item.source.label) } label: {
                    CurveRow(
                        title: item.source.label,
                        detail: percent(item.amount / sum) + " du total",
                        value: item.amount.wholeEuros,
                        valueColor: CurvePalette.plus,
                        isMasked: isMasked,
                        showsChevron: true,
                        icon: item.source.icon,
                        iconColor: CurvePalette.plus
                    )
                }
                .buttonStyle(.plain)
            }
        }
        CurveCard { allOperationsButton }
    }

    @ViewBuilder
    private var statisticsList: some View {
        let stats = MonthStatistics(shown)
        Picker("Durée", selection: $span) {
            ForEach([3, 6, 12], id: \.self) { Text("\($0) mois").tag($0) }
        }
        .pickerStyle(.segmented)
        CurveCard { CurveRow(
            title: "Taux d’épargne : \(percent(stats.savingsRate))",
            detail: goal > 0 ? "Objectif \(percent(goal))" : "En moyenne sur la durée choisie",
            share: goal > 0 ? stats.savingsRate / goal : stats.savingsRate,
            barColor: CurvePalette.plus
        ) }

        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            tile("Dépenses", stats.expenseTrend == 0 ? "Stables" : (stats.expenseTrend > 0 ? "+" : "") + percent(stats.expenseTrend),
                 detail: "seconde moitié de la période", isAmount: false)
            tile("Mis de côté", stats.averageSavings.wholeEuros, detail: "par mois")
            tile("Meilleur mois", stats.best.map { $0.rest.wholeEuros } ?? "Aucun", detail: stats.best.map { "de reste en \(name($0))" })
            tile("Mois le plus chargé", stats.heaviest.map { $0.expenses.wholeEuros } ?? "Aucun", detail: stats.heaviest.map { "en \(name($0))" })
        }

        CurveCard {
            CurveCardTitle(text: "Reçu et dépensé")
            MonthBars(months: shown, isMasked: isMasked)
        }

        CurveCard {
            CurveCardTitle(text: "Dépenses moyennes par mois")
            ForEach(stats.categories.prefix(8), id: \.name) { item in
                let category = categories.first { $0.name == item.name }
                CurveRow(
                    title: item.name, value: item.amount.wholeEuros, isMasked: isMasked,
                    share: item.amount / max(1, stats.categories.first?.amount ?? 1),
                    barColor: category?.color ?? CurvePalette.ink,
                    icon: category?.icon ?? "tag",
                    iconColor: category?.color ?? CurvePalette.dim
                )
            }
        }
        CurveCard { link("Statistiques détaillées", icon: "chart.xyaxis.line") { ChartsView() } }
    }

    @ViewBuilder
    private var advancedList: some View {
        CurveCard {
            link("Budgets", icon: "chart.bar") { BudgetOverviewView() }
            link("Tendance par catégorie", icon: "chart.line.uptrend.xyaxis") { CategoryTrendsView() }
            link("Comparer deux mois", icon: "arrow.left.arrow.right") { MonthComparisonView() }
            link("Évolution du solde", icon: "chart.xyaxis.line") { BalanceEvolutionView() }
        }
        CurveCard {
            CurveCardTitle(text: "Solde à la fin de chaque mois")
            ForEach(shown.reversed()) { month in
                let isCurrent = month.start == months.last?.start
                Button {
                    HapticService.selection()
                    chosenPoint = nil
                    chosenMonth = isCurrent ? nil : month.start
                } label: {
                    CurveRow(
                        title: CurveDates.monthYear(month.start).capitalizedFirst,
                        detail: isCurrent ? "En cours" : nil,
                        value: month.closingBalance.wholeEuros,
                        valueColor: month.closingBalance < 0 ? CurvePalette.problem : CurvePalette.ink,
                        isMasked: isMasked
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var yearList: some View {
        let base = shown.reduce(0) { $0 + $1.baseIncome }
        let savings = shown.reduce(0) { $0 + $1.savings }
        let rate = base > 0 ? min(1, savings / base) : 0
        CurveCard { CurveRow(
            title: "Taux d’épargne : \(percent(rate))",
            detail: goal > 0 ? "Objectif \(percent(goal))" : nil,
            share: goal > 0 ? rate / goal : rate,
            barColor: CurvePalette.plus
        ) }
        CurveCard {
            CurveCardTitle(text: "Détail mois par mois")
            Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 0) {
                GridRow {
                    Text("Mois").gridColumnAlignment(.leading)
                    Text("Reçu")
                    Text("Dépensé")
                    Text("Reste")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CurvePalette.dim)
                .padding(.vertical, 6)
                ForEach(shown) { month in
                    Divider()
                    GridRow {
                        Text(CurveDates.monthShort(month.start).capitalizedFirst)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Group {
                            Text(month.income.wholeEuros)
                            Text(month.expenses.wholeEuros)
                            Text(month.rest.wholeEuros)
                                .foregroundStyle(month.rest < 0 ? CurvePalette.problem : CurvePalette.plus)
                        }
                        .blur(radius: isMasked ? 6 : 0)
                    }
                    .font(.subheadline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.vertical, 9)
                }
            }
            .foregroundStyle(CurvePalette.ink)
        }
        CurveCard {
            link("Bilan détaillé", icon: "doc.text") { AnnualSummaryView() }
            link("Exporter en PDF", icon: "square.and.arrow.up") { PDFExportView() }
        }
    }

    // MARK: - Éléments

    private func tile(_ title: String, _ value: String, detail: String?, isAmount: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(CurvePalette.dim)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .blur(radius: isMasked && isAmount ? 8 : 0)
            Text(detail ?? " ").font(.caption).foregroundStyle(CurvePalette.dim)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(CurvePalette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(CurvePalette.card, in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .accessibilityElement(children: .combine)
    }

    private var allOperationsButton: some View {
        Button { open(.all, title: "Opérations") } label: {
            CurveRow(title: "Toutes les opérations du mois", showsChevron: true, icon: "list.bullet")
        }
        .buttonStyle(.plain)
    }

    private func link<Destination: View>(_ title: String, icon: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination().toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            CurveRow(title: title, showsChevron: true, icon: icon)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Détails

    private func open(_ scope: CurveOperationsView.Scope, title: String) {
        page = OperationsPage(
            title: title, when: when, scope: scope,
            start: summarized.first?.start ?? .distantPast, end: summarized.last?.end ?? .distantFuture,
            showsIncomes: tab == .incomes
        )
    }

    private func open(_ category: BanquePerso.Category?) {
        guard let category else { return }
        open(.category(category.id), title: category.name)
    }
}

/// Deux barres par mois : reçu et dépensé.
private struct MonthBars: View {
    let months: [MonthAnalysis]
    let isMasked: Bool

    var body: some View {
        let top = max(1, months.flatMap { [$0.income, $0.expenses] }.max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(months) { month in
                    VStack(spacing: 4) {
                        HStack(alignment: .bottom, spacing: 2) {
                            bar(month.income / top, color: CurvePalette.plus)
                            bar(month.expenses / top, color: CurvePalette.ink)
                        }
                        .frame(height: 100, alignment: .bottom)
                        Text(CurveDates.monthShort(month.start).prefix(1).uppercased())
                            .font(.caption)
                            .foregroundStyle(CurvePalette.dim)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(CurveDates.monthYear(month.start))
                    .accessibilityValue(isMasked ? "Montants masqués" : "Reçu \(month.income.wholeEuros), dépensé \(month.expenses.wholeEuros)")
                }
            }
            HStack(spacing: 16) {
                key("Reçu", color: CurvePalette.plus)
                key("Dépensé", color: CurvePalette.ink)
            }
        }
        .padding(.top, 8)
    }

    private func bar(_ share: Double, color: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: AppDesign.smallCornerRadius, topTrailingRadius: AppDesign.smallCornerRadius)
            .fill(color)
            .frame(maxWidth: .infinity)
            .frame(height: max(2, 100 * share))
    }

    private func key(_ title: String, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius).fill(color).frame(width: 10, height: 10)
            Text(title).font(.footnote).foregroundStyle(CurvePalette.dim)
        }
    }
}

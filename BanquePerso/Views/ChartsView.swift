import SwiftUI
import SwiftData
import Charts

/// Écran Statistiques : indicateurs clés, évolution mensuelle et dépenses par catégorie.
struct ChartsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    private var profile: UserProfile { profileManager.activeProfile }
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    private var savingsGoalPercent: Int { profile.savingsGoalPercent }
    @State private var vm = AnalyticsViewModel()


    /// Comptes épargne (Livret A, etc.) — même filtre que l'accueil pour le solde livrets.
    private var savingsAccounts: [Account] { cachedSavingsAccounts }

    /// Solde total des livrets à la fin de la période affichée (données comme sur l'accueil).
    private var livretBalanceAtEndOfPeriod: Double {
        guard let range = chartDateRange, !savingsAccounts.isEmpty else { return 0 }
        let cal = Calendar.current
        if let lastPeriodStart = periodRanges.last.map({ cal.startOfDay(for: $0.start) }),
           let cached = cachedLivretByPeriodStart[lastPeriodStart] {
            return cached
        }
        guard let lastDay = cal.date(byAdding: .day, value: -1, to: range.end) else { return 0 }
        return livretTotal(at: cal.startOfDay(for: lastDay), rangeStart: range.start)
    }

    @State private var selectedPeriod: Int = 6
    @State private var cachedSalaryDates: [Date] = []
    @State private var chartSnapshots: [ChartTransactionSnapshot] = []
    /// Cache des soldes livret par mois (clé = startOfDay(periodRange.start) pour cohérence).
    @State private var cachedLivretByPeriodStart: [Date: Double] = [:]
    /// True une fois le premier chargement (dates salaire + transactions + cache livret) terminé — évite de calculer tout au premier rendu.
    @State private var isStatisticsDataReady = false
    /// True pendant le rechargement après changement de période (évite que l'UI paraisse figée).
    @State private var isUpdatingPeriod = false

    /// Animation d'apparition douce du contenu de l'écran.
    @State private var isContentVisible = false
    /// Onglet sélectionné : 0 = Vue d'ensemble, 1 = Catégories, 2 = Évolution
    @State private var selectedTab: Int = 0

    /// Données dérivées mises en cache au chargement uniquement — évite les recalculs coûteux du body au déverrouillage.
    @State private var cachedMonthlyData: [MonthlyData] = []
    @State private var cachedExpensesByCategory: [(CategoryDisplay, Double)] = []
    @State private var cachedAverageMonthlySavingsCategory: Double = 0

    /// Statistiques dérivées (cachées pour éviter filter/reduce à chaque render).
    @State private var cachedTotalCurrentExpenses: Double = 0
    @State private var cachedTotalIncomePeriod: Double = 0
    @State private var cachedTotalExpensesPeriod: Double = 0
    @State private var cachedNonEmptyMonths: [MonthlyData] = []
    @State private var cachedAverageMonthlyExpenses: Double = 0
    @State private var cachedAverageMonthlyIncome: Double = 0
    @State private var cachedAverageMonthlyBaseIncome: Double = 0
    @State private var cachedAverageSavingsRate: Double = 0
    @State private var cachedAverageAchievementRate: Double = 0
    @State private var cachedBestMonth: MonthlyData?
    @State private var cachedWorstMonth: MonthlyData?
    @State private var cachedExpenseTrend: Double = 0
    @State private var cachedSavingsAccounts: [Account] = []

    private var useSalaryDates: Bool {
        !cachedSalaryDates.isEmpty
    }

    private var periodRanges: [(start: Date, end: Date)] {
        let cal = Calendar.current
        if useSalaryDates, !cachedSalaryDates.isEmpty {
            let available = Array(cachedSalaryDates.prefix(selectedPeriod))
            guard !available.isEmpty else { return calendarPeriodRanges(cal: cal) }
            let chrono = available.reversed() as [Date]
            // Une plage = du versement au versement suivant (dernière plage ouverte jusqu’à la fin des données).
            return chrono.enumerated().map { i, start in
                let end: Date = (i + 1 < chrono.count) ? chrono[i + 1] : Date.distantFuture
                return (start: start, end: end)
            }
        }
        return calendarPeriodRanges(cal: cal)
    }

    private func calendarPeriodRanges(cal: Calendar) -> [(start: Date, end: Date)] {
        var start = Date().startOfSalaryPeriod(salaryDay: salaryDay)
        var list: [(Date, Date)] = []
        for _ in 0..<selectedPeriod {
            let end = start.endOfSalaryPeriod(salaryDay: salaryDay)
            list.append((start, end))
            start = cal.date(byAdding: .month, value: -1, to: start) ?? start
        }
        return list.reversed()
    }

    private func transactions(for periodStart: Date, periodEnd: Date) -> [ChartTransactionSnapshot] {
        chartSnapshots.filter { $0.date >= periodStart && $0.date < periodEnd }
    }

    /// Données mensuelles (lecture depuis le cache rempli au chargement — évite recalcul au déverrouillage).
    private var monthlyData: [MonthlyData] { cachedMonthlyData }

    private var chartDateRange: (start: Date, end: Date)? {
        let ranges = periodRanges
        guard let first = ranges.first, let last = ranges.last else { return nil }
        return (first.start, last.end)
    }

    private var selectedPeriodDateRange: (start: Date, end: Date)? { chartDateRange }

    /// Dépenses par catégorie (lecture depuis le cache rempli au chargement).
    private var expensesByCategory: [(CategoryDisplay, Double)] { cachedExpensesByCategory }

    private var totalCurrentExpenses: Double { cachedTotalCurrentExpenses }
    private var totalIncomePeriod: Double { cachedTotalIncomePeriod }
    private var totalExpensesPeriod: Double { cachedTotalExpensesPeriod }
    private var balancePeriod: Double { cachedTotalIncomePeriod - cachedTotalExpensesPeriod }

    // MARK: - Indicateurs clés
    private var nonEmptyMonths: [MonthlyData] { cachedNonEmptyMonths }
    private var averageMonthlyExpenses: Double { cachedAverageMonthlyExpenses }
    private var averageMonthlyIncome: Double { cachedAverageMonthlyIncome }
    private var averageMonthlyBaseIncome: Double { cachedAverageMonthlyBaseIncome }
    private var averageMonthlySavingsCategory: Double { cachedAverageMonthlySavingsCategory }
    private var averageSavingsRate: Double { cachedAverageSavingsRate }
    private var averageAchievementRate: Double { cachedAverageAchievementRate }
    private var bestMonth: MonthlyData? { cachedBestMonth }
    private var worstMonth: MonthlyData? { cachedWorstMonth }
    private var expenseTrend: Double { cachedExpenseTrend }

    private func refreshSalaryDatesCache() {
        cachedSalaryDates = vm.refreshSalaryDatesCache(
            context: profileManager.modelContextForSalaryPeriodDetection,
            salaryDay: salaryDay,
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
        )
    }

    private func livretTotal(at date: Date, rangeStart: Date, context: ModelContext? = nil) -> Double {
        vm.livretTotal(at: date, rangeStart: rangeStart, savingsAccounts: savingsAccounts, context: context ?? modelContext)
    }

    private func refreshLivretCache(context: ModelContext? = nil) {
        cachedLivretByPeriodStart = vm.buildLivretCache(
            periodRanges: periodRanges,
            savingsAccounts: savingsAccounts,
            context: context ?? modelContext
        )
    }

    private func loadChartTransactions(context: ModelContext? = nil) -> [ChartTransactionSnapshot] {
        guard let range = chartDateRange else { return [] }
        return vm.loadChartTransactions(context: context ?? modelContext, start: range.start, end: range.end)
    }

    /// Recalcule les agrégats ; **doit être attendu** avant de masquer le chargement ou d’afficher « données insuffisantes »
    /// (sinon `cachedMonthlyData` reste un cran en retard sur `selectedPeriod` → flash d’erreur).
    private func updateDerivedCacheFromSnapshots(_ snapshots: [ChartTransactionSnapshot]) async {
        let ranges = periodRanges
        let selectedRange = selectedPeriodDateRange
        let livretCache = cachedLivretByPeriodStart
        let derived = await vm.computeDerivedDataAsync(
            snapshots: snapshots,
            periodRanges: ranges,
            selectedPeriodDateRange: selectedRange,
            livretByPeriodStart: livretCache
        )
        cachedMonthlyData = derived.monthlyData
        cachedExpensesByCategory = derived.expensesByCategory
        cachedAverageMonthlySavingsCategory = derived.averageMonthlySavingsCategory
        refreshStatsCaches()
    }

    /// Recalcule les statistiques dérivées une seule fois (au lieu de chaque render).
    private func refreshStatsCaches() {
        let md = cachedMonthlyData
        cachedSavingsAccounts = profileManager.activeProfile.showEpargne
            ? accounts.filter { $0.showInEpargneSection && !$0.isHidden && ($0.finaryAccountId == nil || $0.isSavings) }
            : []
        cachedTotalCurrentExpenses = cachedExpensesByCategory.reduce(0) { $0 + $1.1 }
        cachedTotalIncomePeriod = md.reduce(0) { $0 + $1.income }
        cachedTotalExpensesPeriod = md.reduce(0) { $0 + $1.expenses }
        cachedNonEmptyMonths = md.filter { $0.income > 0 || $0.expenses > 0 }

        let expMonths = md.filter { $0.expenses > 0 }
        cachedAverageMonthlyExpenses = expMonths.isEmpty ? 0 : expMonths.reduce(0) { $0 + $1.expenses } / Double(expMonths.count)
        let incMonths = md.filter { $0.income > 0 }
        cachedAverageMonthlyIncome = incMonths.isEmpty ? 0 : incMonths.reduce(0) { $0 + $1.income } / Double(incMonths.count)
        let baseMonths = md.filter { $0.baseIncome > 0 }
        cachedAverageMonthlyBaseIncome = baseMonths.isEmpty ? 0 : baseMonths.reduce(0) { $0 + $1.baseIncome } / Double(baseMonths.count)

        let base = cachedAverageMonthlyBaseIncome
        cachedAverageSavingsRate = base > 0 ? min(1, cachedAverageMonthlySavingsCategory / base) : 0
        
        let achievements = md.compactMap { d -> Double? in
            let goalAmount = d.baseIncome * Double(savingsGoalPercent) / 100.0
            guard goalAmount > 0 else { return nil }
            return d.savings / goalAmount
        }
        cachedAverageAchievementRate = achievements.isEmpty ? 0 : achievements.reduce(0, +) / Double(achievements.count)

        cachedBestMonth = cachedNonEmptyMonths.max { ($0.income - $0.expenses) < ($1.income - $1.expenses) }
        cachedWorstMonth = cachedNonEmptyMonths.min { ($0.income - $0.expenses) < ($1.income - $1.expenses) }

        let half = md.count / 2
        if half > 0 {
            let first = md.prefix(half).reduce(0) { $0 + $1.expenses }
            let second = md.suffix(half).reduce(0) { $0 + $1.expenses }
            cachedExpenseTrend = first > 0 ? (second - first) / first : 0
        } else {
            cachedExpenseTrend = 0
        }
    }

    private func shortMonthLabel(_ date: Date) -> String {
        AnalyticsViewModel.shortMonthLabel(date)
    }

    private struct ReliquatMoisRow: Identifiable {
        let id: String
        let start: Date
        let label: String
        let amount: Double?
        /// Composantes du calcul (absentes pour les valeurs enregistrées par l'ancienne version).
        let breakdown: DashboardCarryOverStore.Breakdown?
    }

    /// Mois dont le détail du reliquat est déplié.
    @State private var expandedReliquatId: String?

    /// Lignes du tableau reliquat : mois les plus récents en premier (même plage que « Période analysée »).
    /// Les mois passés sans valeur enregistrée sont masqués ; la période en cours reste affichée (même sans donnée).
    private var reliquatParMoisRows: [ReliquatMoisRow] {
        let cal = Calendar.current
        let hist = DashboardViewModel.reliquatHistory(for: profile.id)
        let details = DashboardCarryOverStore.breakdowns(for: profile.id)
        return periodRanges.reversed().enumerated().compactMap { index, range in
            let start = cal.startOfDay(for: range.start)
            let key = String(Int(start.timeIntervalSince1970))
            // Seuls les reliquats basés sur un relevé réel du solde sont affichés : les valeurs
            // reconstituées depuis les opérations étaient trop souvent fausses.
            let detail = details[key].flatMap { ($0.isEstimated ?? true) ? nil : $0 }
            let amount = detail.flatMap { _ in hist[key] }
            if amount == nil, index > 0 { return nil }
            return ReliquatMoisRow(
                id: key,
                start: start,
                label: shortMonthLabel(start),
                amount: amount,
                breakdown: detail
            )
        }
    }

    var body: some View {
        Group {
            if !isStatisticsDataReady {
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.2)
                    Text("Chargement…")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, AppDesign.horizontalPadding)
            } else {
                VStack(spacing: 0) {
                    Picker("", selection: $selectedTab) {
                        Text("Vue d'ensemble").tag(0)
                        Text("Catégories").tag(1)
                        Text("Évolution").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, AppDesign.horizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                    ScrollView {
                        LazyVStack(spacing: 16) {
                            if selectedTab != 2 {
                                periodPickerCard
                            }
                            Group {
                                if chartSnapshots.isEmpty && selectedTab != 2 {
                                    chartsEmptyView
                                } else if !isUpdatingPeriod && nonEmptyMonths.count < selectedPeriod && selectedTab != 2 {
                                    insufficientDataMessage
                                } else {
                                    switch selectedTab {
                                    case 1: categoriesTabContent
                                    case 2: evolutionTabContent
                                    default: overviewTabContent
                                    }
                                }
                            }
                            .opacity(isUpdatingPeriod && selectedTab != 2 ? 0.65 : 1)
                            .animation(AppMotion.easeShort, value: isUpdatingPeriod)
                            .allowsHitTesting(!isUpdatingPeriod || selectedTab == 2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, AppDesign.horizontalPadding)
                        .padding(.top, 8)
                        .padding(.bottom, 40)
                        .opacity(isContentVisible ? 1 : 0)
                        .offset(y: isContentVisible ? 0 : 8)
                        .animation(AppMotion.cardSpring, value: isContentVisible)
                    }
                    .id(selectedTab)
                }
                .refreshable {
                    refreshSalaryDatesCache()
                    let snapshots = loadChartTransactions()
                    chartSnapshots = snapshots
                    refreshLivretCache()
                    await updateDerivedCacheFromSnapshots(snapshots)
                }
            }
        }
        .background(AppDesign.background)
        .navigationTitle("Statistiques")
        .appPageHeader()
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    AnnualSummaryView()
                } label: {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(CurveDesign.barAccent)
                }
            }
        }
        .onAppear {
            withAnimation(AppMotion.cardSpring) {
                isContentVisible = true
            }
        }
        .task {
            // Historique « Reliquat par mois » : recalculé ici seulement, pas à chaque rafraîchissement de l'Accueil.
            DashboardViewModel.retainedViewModel(forProfileId: profile.id).refreshCarryOver(
                context: modelContext,
                defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile),
                includeHistory: true
            )
            guard chartSnapshots.isEmpty else {
                isStatisticsDataReady = true
                return
            }
            isStatisticsDataReady = false
            refreshSalaryDatesCache()
            let snapshots = loadChartTransactions()
            chartSnapshots = snapshots
            refreshLivretCache()
            await updateDerivedCacheFromSnapshots(snapshots)
            isStatisticsDataReady = true
        }
        .onChange(of: selectedPeriod) {
            guard isStatisticsDataReady else { return }
            isUpdatingPeriod = true
            Task {
                await Task.yield()
                let snapshots = loadChartTransactions()
                chartSnapshots = snapshots
                refreshLivretCache()
                await updateDerivedCacheFromSnapshots(snapshots)
                isUpdatingPeriod = false
            }
        }
        .onChange(of: cachedSalaryDates.count) {
            guard isStatisticsDataReady else { return }
            isUpdatingPeriod = true
            Task {
                await Task.yield()
                let snapshots = loadChartTransactions()
                chartSnapshots = snapshots
                refreshLivretCache()
                await updateDerivedCacheFromSnapshots(snapshots)
                isUpdatingPeriod = false
            }
        }
        .onChange(of: profileManager.activeProfile) { _, _ in
            guard isStatisticsDataReady else { return }
            isUpdatingPeriod = true
            Task {
                await Task.yield()
                let ctx = profileManager.activeContainer.mainContext
                refreshSalaryDatesCache()
                let snapshots = loadChartTransactions(context: ctx)
                chartSnapshots = snapshots
                refreshLivretCache(context: ctx)
                await updateDerivedCacheFromSnapshots(snapshots)
                isUpdatingPeriod = false
            }
        }
        .onChange(of: salaryDay) { _, _ in
            guard isStatisticsDataReady else { return }
            isUpdatingPeriod = true
            Task {
                await Task.yield()
                let snapshots = loadChartTransactions()
                chartSnapshots = snapshots
                refreshLivretCache()
                await updateDerivedCacheFromSnapshots(snapshots)
                isUpdatingPeriod = false
            }
        }
        .onChange(of: appEventBus.didDeleteAllDataToken) { _, _ in
            chartSnapshots = []
            cachedSalaryDates = []
            cachedMonthlyData = []
            cachedExpensesByCategory = []
            cachedAverageMonthlySavingsCategory = 0
        }
        .onChange(of: appEventBus.transactionsChangedToken) { _, _ in
            guard isStatisticsDataReady else { return }
            Task {
                refreshSalaryDatesCache()
                let snapshots = loadChartTransactions()
                chartSnapshots = snapshots
                refreshLivretCache()
                await updateDerivedCacheFromSnapshots(snapshots)
            }
        }
    }

    // MARK: - Onglet Vue d'ensemble

    private var overviewTabContent: some View {
        Group {
            summaryCardsSection
            reliquatParMoisCard
            revenueExpenseBarChart
            savingsRateCard
        }
    }

    @ViewBuilder
    private var reliquatParMoisCard: some View {
        let rows = reliquatParMoisRows
        if rows.isEmpty {
            EmptyView()
        } else {
            AppSectionCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                                .fill(AppDesign.settingsBlue.opacity(0.12))
                                .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                            Image(systemName: "chart.line.uptrend.xyaxis")
                                .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
                                .foregroundStyle(AppDesign.settingsBlue)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Reliquat par mois")
                                .font(.headline)
                                .fontWeight(.semibold)
                                .foregroundStyle(AppDesign.titleColor)
                            Text(rows.contains { $0.amount != nil }
                                 ? "Reste sur le compte avant salaire"
                                 : "Reste sur le compte avant salaire, calculé à partir du solde relevé par l’app la veille du salaire. Disponible dès le prochain salaire.")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            Button {
                                guard row.breakdown != nil else { return }
                                withAnimation(AppMotion.cardSpring) {
                                    expandedReliquatId = expandedReliquatId == row.id ? nil : row.id
                                }
                            } label: {
                                HStack {
                                    Text(row.label)
                                        .font(.subheadline)
                                        .foregroundStyle(AppDesign.titleColor)
                                    Spacer()
                                    if let amt = row.amount {
                                        Text(amt.currencyFormatted)
                                            .font(.subheadline)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(amt >= 0 ? AppDesign.titleColor : AppDesign.brickRed)
                                            .blur(radius: maskAmounts ? 12 : 0)
                                    } else {
                                        Text("—")
                                            .font(.subheadline)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                    if row.breakdown != nil {
                                        Image(systemName: expandedReliquatId == row.id ? "chevron.up" : "chevron.down")
                                            .font(.caption)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                }
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if expandedReliquatId == row.id, let detail = row.breakdown {
                                reliquatDetail(detail, start: row.start)
                                    .padding(.bottom, 8)
                            }
                            if row.id != rows.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
    }

    /// Détail du calcul : relevé du solde le plus proche du salaire, corrigé des opérations entre les deux.
    private func reliquatDetail(_ detail: DashboardCarryOverStore.Breakdown, start: Date) -> some View {
        let fr = Locale(identifier: "fr_FR")
        let anchorDate = detail.anchorDate ?? detail.computedAt
        let salaryDate = detail.salaryDate ?? start
        let anchorLabel = anchorDate.formatted(.dateTime.day().month(.abbreviated).locale(fr))
        let salaryLabel = salaryDate.formatted(.dateTime.day().month(.abbreviated).locale(fr))
        let anchorIsAfterSalary = Calendar.current.startOfDay(for: anchorDate) >= Calendar.current.startOfDay(for: salaryDate)
        return VStack(alignment: .leading, spacing: 6) {
            reliquatDetailLine("Solde relevé le \(anchorLabel)", detail.balanceAtComputation.currencyFormatted)
            if abs(detail.netSinceStart) >= 0.005 {
                reliquatDetailLine(
                    anchorIsAfterSalary ? "Opérations depuis le salaire" : "Opérations jusqu’au salaire",
                    (detail.netSinceStart >= 0 ? "−" : "+") + abs(detail.netSinceStart).currencyFormatted
                )
                if anchorIsAfterSalary {
                    reliquatDetailLine("  dont salaire du \(salaryLabel)", detail.detectedSalary > 0 ? detail.detectedSalary.currencyFormatted : "non détecté", secondary: true)
                }
            }
            Divider()
            reliquatDetailLine("Reste avant salaire", detail.amount.currencyFormatted, emphasized: true)
            Text("Basé sur le solde réel relevé par l’app au plus près du salaire.")
                .font(.caption2)
                .foregroundStyle(AppDesign.captionColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(AppDesign.background.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }

    private func reliquatDetailLine(_ title: String, _ value: String, secondary: Bool = false, emphasized: Bool = false) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(secondary ? AppDesign.captionColor : AppDesign.bodyColor)
            Spacer()
            Text(value)
                .fontWeight(emphasized ? .semibold : .regular)
                .foregroundStyle(secondary ? AppDesign.captionColor : AppDesign.titleColor)
                .blur(radius: maskAmounts ? 8 : 0)
        }
        .font(secondary ? .caption2 : .caption)
    }

    // MARK: - Onglet Catégories

    private var categoriesTabContent: some View {
        Group {
            categoryBarsSection
            CategoryTrendsView()
        }
    }

    // MARK: - Onglet Évolution

    private var evolutionTabContent: some View {
        Group {
            BalanceEvolutionView()
            MonthComparisonView()
            if !nonEmptyMonths.isEmpty {
                trendIndicatorsSection
            }
        }
    }

    // MARK: - Bar chart revenus vs dépenses

    private var revenueExpenseBarChart: some View {
        AppSectionCard {
            VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
                Text("Revenus vs Dépenses")
                    .font(.headline)
                    .fontWeight(.semibold)

                if nonEmptyMonths.isEmpty {
                    Text("Pas encore de données")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    Chart {
                        ForEach(nonEmptyMonths) { data in
                            BarMark(
                                x: .value("Mois", data.label),
                                y: .value("Montant", data.income)
                            )
                            .foregroundStyle(AppDesign.income.gradient)
                            .position(by: .value("Type", "Revenus"))

                            BarMark(
                                x: .value("Mois", data.label),
                                y: .value("Montant", data.expenses)
                            )
                            .foregroundStyle(AppDesign.expense.gradient)
                            .position(by: .value("Type", "Dépenses"))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading) { value in
                            if let amount = value.as(Double.self) {
                                AxisValueLabel {
                                    Text(Self.abbreviatedAmount(amount))
                                        .font(.caption2)
                                }
                                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.3, dash: [4]))
                            }
                        }
                    }
                    .chartLegend(position: .top, alignment: .leading)
                    .chartForegroundStyleScale([
                        "Revenus": AppDesign.income,
                        "Dépenses": AppDesign.expense
                    ])
                    .frame(height: 200)
                    .blur(radius: maskAmounts ? 6 : 0)
                }
            }
        }
    }

    static func abbreviatedAmount(_ value: Double) -> String {
        if value >= 1000 { return "\(Int(value / 1000))k" }
        return "\(Int(value))"
    }

    // MARK: - Taux d'épargne

    @ViewBuilder
    private var savingsRateCard: some View {
        if profileManager.activeProfile.showEpargne, savingsGoalPercent > 0 {
            let progress = averageAchievementRate
            
            let savingsColor: Color = progress >= 0.99 ? AppDesign.accent : progress >= 0 ? AppDesign.orange : AppDesign.brickRed
            // Libellés plus courts -> meilleur rendu dans la pastille.
            let statusText = progress >= 0.99 ? "Atteint" : progress >= 0.5 ? "En bonne voie" : progress >= 0 ? "À renforcer" : "Déficit"

            AppSectionCard {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(savingsColor.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: progress >= 0.99 ? "target" : "scope")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(savingsColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(savingsGoalPercent > 0 ? "Objectif d'épargne (\(savingsGoalPercent)%)" : "Taux d'épargne")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        
                        VStack(alignment: .leading, spacing: 0) {
                            Text(String(format: "%.0f %%", progress * 100))
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundStyle(savingsColor)
                        }
                    }

                    Spacer()

                    VStack(alignment: .center, spacing: 4) {
                        Text(statusText)
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .foregroundStyle(savingsColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, alignment: .center)
                        
                        Text(selectedPeriod == 1 ? "Ce mois" : "Moy. sur \(selectedPeriod) mois")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                        // Taille fixe pour éviter un "jump" de largeur selon le texte
                        // (Atteint / En bonne voie / À renforcer / Déficit).
                        .frame(width: 132, alignment: .center)
                        .padding(.vertical, 5)
                        .background(savingsColor.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous))
                }
            }
        }
    }

    // MARK: - Indicateurs tendance (onglet Évolution)

    private var trendIndicatorsSection: some View {
        let trendColor: Color = expenseTrend <= -0.05 ? AppDesign.accent : expenseTrend >= 0.05 ? AppDesign.orange : AppDesign.expense
        return AppSectionCard {
            VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
                Text("Tendances")
                    .font(.headline)
                    .fontWeight(.semibold)

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: AppSpacing.gridItem),
                        GridItem(.flexible(), spacing: AppSpacing.gridItem)
                    ],
                    alignment: .leading,
                    spacing: AppSpacing.gridItem
                ) {
                    indicatorTile(
                        icon: expenseTrend >= 0.05 ? "arrow.up.right" : expenseTrend <= -0.05 ? "arrow.down.right" : "minus",
                        title: "Tendance dépenses",
                        value: expenseTrend == 0 ? "Stable" : String(format: "%+.0f %%", expenseTrend * 100),
                        color: trendColor,
                        subtitle: expenseTrend >= 0.05 ? "En hausse" : expenseTrend <= -0.05 ? "En baisse" : "Stable"
                    )

                    indicatorTile(
                        icon: "arrow.up.circle.fill",
                        title: "Dépenses / mois",
                        value: averageMonthlyExpenses.currencyFormatted,
                        color: AppDesign.expense,
                        subtitle: nil
                    )

                    if let best = bestMonth, let worst = worstMonth, best.label != worst.label {
                        indicatorTile(
                            icon: "star.fill",
                            title: "Meilleur mois",
                            value: best.label,
                            color: AppDesign.accent,
                            subtitle: (best.income - best.expenses).currencyFormatted
                        )

                        indicatorTile(
                            icon: "exclamationmark.triangle.fill",
                            title: "Mois le + chargé",
                            value: worst.label,
                            color: AppDesign.orange,
                            subtitle: worst.expenses.currencyFormatted + " dép."
                        )
                    }
                }
            }
        }
    }

    // MARK: - Période (1 / 3 / 6 / 12 mois)
    private var periodPickerBar: some View {
        Picker("Période", selection: $selectedPeriod) {
            Text("1 mois").tag(1)
            Text("3 mois").tag(3)
            Text("6 mois").tag(6)
            Text("12 mois").tag(12)
        }
        .pickerStyle(.segmented)
        .animation(AppMotion.cardSpring, value: selectedPeriod)
    }

    /// Carte d'en-tête des statistiques : sélecteur de période avec le même conteneur que les cartes de l'accueil.
    private var periodPickerCard: some View {
        AppSectionCard {
            VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
                Text("Période analysée")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                periodPickerBar
            }
        }
    }

    // MARK: - Cartes Revenus / Dépenses / Solde sur la période
    private var summaryCardsSection: some View {
        AppSectionCard {
            VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
                Text("Résumé de la période")
                    .font(.headline)
                    .fontWeight(.semibold)

                let items: [(String, Double, Color, String)] = {
                    var base: [(String, Double, Color, String)] = [
                        ("Revenus", totalIncomePeriod, AppDesign.income, "arrow.down.circle.fill"),
                        ("Dépenses", totalExpensesPeriod, AppDesign.expense, "arrow.up.circle.fill"),
                        ("Solde", balancePeriod, balancePeriod >= 0 ? AppDesign.accent : AppDesign.brickRed, "eurosign.circle.fill")
                    ]
                    if !savingsAccounts.isEmpty {
                        base.append(("Livret(s)", livretBalanceAtEndOfPeriod, AppDesign.accent, "banknote.fill"))
                    }
                    return base
                }()

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: AppSpacing.gridItem),
                        GridItem(.flexible(), spacing: AppSpacing.gridItem)
                    ],
                    alignment: .leading,
                    spacing: AppSpacing.gridItem
                ) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        summaryCard(
                            title: item.0,
                            amount: item.1,
                            color: item.2,
                            icon: item.3
                        )
                    }
                }
            }
        }
    }

    private func summaryCard(title: String, amount: Double, color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Text(amount.currencyFormatted)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .blur(radius: maskAmounts ? 12 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(AppSpacing.cardInner)
        .background(color.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }

    private struct IndicatorTileData: Identifiable {
        var id: String { title }
        let icon: String
        let title: String
        let value: String
        let color: Color
        let subtitle: String?
    }

    private func indicatorTile(icon: String, title: String, value: String, color: Color, subtitle: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .lineLimit(1)
            }
            Text(value)
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
                .blur(radius: maskAmounts ? 12 : 0)
            if let sub = subtitle {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(color)
                    .blur(radius: maskAmounts ? 12 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(AppSpacing.cardInner)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }

    // MARK: - Dépenses par catégorie (barres horizontales)
    private var categoryBarsSection: some View {
        AppSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Dépenses par catégorie")
                        .font(.headline)
                        .fontWeight(.semibold)
                    Spacer()
                    if totalCurrentExpenses > 0 {
                        Text(totalCurrentExpenses.currencyFormatted)
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                            .blur(radius: maskAmounts ? 12 : 0)
                    }
                }

                if expensesByCategory.isEmpty {
                    Text("Aucune dépense sur cette période")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    VStack(spacing: 14) {
                        ForEach(expensesByCategory.prefix(8), id: \.0.id) { categoryDisplay, amount in
                            categoryBarRow(categoryDisplay: categoryDisplay, amount: amount)
                        }
                    }
                }
            }
        }
    }

    private var insufficientDataMessage: some View {
        VStack(spacing: 16) {
            Image(systemName: "calendar.badge.exclamationmark")
                .font(.system(size: 48))
                .foregroundStyle(AppDesign.orange)
            Text("Données insuffisantes")
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
            Text(nonEmptyMonths.count == 0
                 ? "Aucune donnée disponible pour cette période."
                 : "Il manque des données : \(nonEmptyMonths.count) mois disponible\(nonEmptyMonths.count > 1 ? "s" : "") sur \(selectedPeriod) demandé\(selectedPeriod > 1 ? "s" : "").")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
            Text("Synchronisez vos comptes ou choisissez une période plus courte.")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }

    private var chartsEmptyView: some View {
        AppSectionCard {
            EmptyStateView(
                icon: "square.grid.2x2",
                title: "Pas encore de catégories",
                subtitle: "Crée des catégories pour organiser tes dépenses"
            )
        }
    }

    private func categoryBarRow(categoryDisplay: CategoryDisplay, amount: Double) -> some View {
        let pct = totalCurrentExpenses > 0 ? amount / totalCurrentExpenses : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                        .fill(categoryDisplay.color.opacity(0.15))
                        .frame(width: AppDesign.iconBackgroundSizeSmall, height: AppDesign.iconBackgroundSizeSmall)
                    Image(systemName: categoryDisplay.icon.isEmpty ? "tag.fill" : categoryDisplay.icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(categoryDisplay.color)
                }
                Text(categoryDisplay.name)
                    .font(.subheadline)
                Spacer(minLength: 8)
                Text(amount.currencyFormatted)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .blur(radius: maskAmounts ? 12 : 0)
                Text(pct > 0 && pct < 0.01 ? "< 1%" : String(format: "%.0f%%", pct * 100))
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(width: 36, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(AppDesign.titleColor.opacity(0.07))
                        .frame(height: 7)
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(categoryDisplay.color.opacity(0.85))
                        .frame(width: geo.size.width * CGFloat(pct), height: 7)
                }
            }
            .frame(height: 7)
        }
    }
}

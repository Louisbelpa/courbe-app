import SwiftUI
import SwiftData
import Charts

/// Bilan annuel : revenus, dépenses, épargne mois par mois pour une année donnée.
struct AnnualSummaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \EpargneSnapshot.date, order: .forward) private var epargneSnapshots: [EpargneSnapshot]
    @Environment(ProfileManager.self) private var profileManager
    private var profile: UserProfile { profileManager.activeProfile }
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    private var savingsGoalPercent: Int { profile.savingsGoalPercent }
    private var savingsGoalFraction: Double { savingsGoalPercent > 0 ? Double(savingsGoalPercent) / 100.0 : 0.15 }

    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())
    @State private var snapshots: [ChartTransactionSnapshot] = []

    @State private var cachedMonthlyRows: [AnnualMonth] = []
    @State private var cachedMonthlyRowsWithData: [AnnualMonth] = []
    @State private var cachedTotalIncome: Double = 0
    @State private var cachedTotalExpenses: Double = 0
    @State private var cachedTotalSavings: Double = 0
    @State private var cachedSavingsRate: Double = 0
    @State private var cachedExpensesByCategory: [(name: String, icon: String, color: Color, amount: Double)] = []
    @State private var cachedHasData: Bool = false

    private var availableYears: [Int] {
        let y = Calendar.current.component(.year, from: Date())
        return [y - 1, y, y + 1]
    }

    private var monthlyRows: [AnnualMonth] { cachedMonthlyRows }
    private var monthlyRowsWithData: [AnnualMonth] { cachedMonthlyRowsWithData }
    private var totalIncome: Double { cachedTotalIncome }
    private var totalExpenses: Double { cachedTotalExpenses }
    private var totalSavings: Double { cachedTotalSavings }
    private var savingsRate: Double { cachedSavingsRate }
    private var expensesByCategory: [(name: String, icon: String, color: Color, amount: Double)] { cachedExpensesByCategory }

    private func isSavingsCategory(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("pargne")
            || name.localizedCaseInsensitiveContains("livret")
            || name.localizedCaseInsensitiveContains("pea")
    }

    private func isSalaryCategory(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("salaire")
    }

    private func salaryCategoryAmount(for snap: ChartTransactionSnapshot) -> Double {
        guard snap.type == .income, !snap.isHidden else { return 0 }
        if snap.incomeSourceRaw == IncomeSource.salary.rawValue { return snap.amount }
        if !snap.splitCategoryAmounts.isEmpty {
            return snap.splitCategoryAmounts.reduce(0) { acc, split in
                isSalaryCategory(split.name) ? acc + split.amount : acc
            }
        }
        let catName = snap.categoryName ?? ""
        return isSalaryCategory(catName) ? snap.amount : 0
    }

    private func recomputeAnnualCaches() {
        let salaryContext = profileManager.modelContextForSalaryPeriodDetection
        let defaultsPid = profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
        let periods = SalaryDetection.periods(
            for: selectedYear,
            from: salaryContext,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsPid
        )
        
        let rows: [AnnualMonth] = periods.map { p in
            let start = p.start
            let end = p.end
            let label = p.label

            let txs = snapshots.filter { $0.date >= start && $0.date < end && !$0.isHidden }
            let income = txs.filter { $0.countsAsIncomeInTotals }.reduce(0) { $0 + $1.amount }
            let expenses = txs.filter { $0.type == .expense }.reduce(0) { $0 + $1.amount }
            let salaryBase = txs.reduce(0) { $0 + salaryCategoryAmount(for: $1) }

            var savings: Double = 0
            for snap in txs {
                if snap.type == .income {
                    if snap.isSavingsWithdrawal {
                        savings -= snap.amount
                    }
                } else if snap.type == .expense {
                    if !snap.splitCategoryAmounts.isEmpty {
                        for split in snap.splitCategoryAmounts where isSavingsCategory(split.name) {
                            savings += split.amount
                        }
                    } else {
                        let catName = snap.categoryName ?? ""
                        if isSavingsCategory(catName) {
                            savings += snap.amount
                        }
                    }
                }
            }
            
            let epargneSnap = epargneSnapshots.last { $0.date < end }
            let epargneEndOfMonth: Double? = epargneSnap.map { $0.total }

            let rowRate = salaryBase > 0 ? savings / salaryBase : 0
            return AnnualMonth(
                label: label,
                income: income,
                expenses: expenses,
                baseIncome: salaryBase,
                epargneEndOfMonth: epargneEndOfMonth,
                savings: max(0, savings),
                savingsRate: rowRate
            )
        }

        cachedMonthlyRows = rows
        cachedMonthlyRowsWithData = rows.filter { $0.income > 0 || $0.expenses > 0 }
        cachedTotalIncome = rows.reduce(0) { $0 + $1.income }
        cachedTotalExpenses = rows.reduce(0) { $0 + $1.expenses }

        let totalBaseIncome = rows.reduce(0) { $0 + $1.baseIncome }

        let totalSavings = rows.reduce(0) { $0 + $1.savings }
        cachedTotalSavings = totalSavings

        cachedSavingsRate = totalBaseIncome > 0 ? min(1, totalSavings / totalBaseIncome) : 0

        let catSnaps = snapshots.filter { !$0.isHidden && $0.type == .expense && $0.categoryName != nil }
        let grouped = Dictionary(grouping: catSnaps) { $0.categoryName ?? "?" }
        cachedExpensesByCategory = grouped.compactMap { name, txs in
            guard let snap = txs.first else { return nil }
            let color = Color(hex: snap.categoryColorHex ?? "") ?? .gray
            let icon = snap.categoryIcon ?? "tag.fill"
            return (name: name, icon: icon, color: color, amount: txs.reduce(0) { $0 + $1.amount })
        }.sorted { $0.amount > $1.amount }

        cachedHasData = cachedMonthlyRowsWithData.count > 0
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                Picker("Année", selection: $selectedYear) {
                    ForEach(availableYears, id: \.self) { year in
                        Text(String(year)).tag(year)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 8)

                if cachedHasData {
                    summarySection
                    barChartSection
                    monthTableSection
                    categorySection
                } else {
                    emptyView
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Bilan \(String(selectedYear))")
        .appPageHeader()
        .onAppear { loadSnapshots(); recomputeAnnualCaches() }
        .onChange(of: selectedYear) { loadSnapshots(); recomputeAnnualCaches() }
    }

    // MARK: - Résumé
    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Résumé \(String(selectedYear))")
                .font(.headline)
                .fontWeight(.semibold)

            HStack(spacing: 12) {
                summaryTile(title: "Revenus", amount: totalIncome, color: AppDesign.income, icon: "arrow.down.circle.fill")
                summaryTile(title: "Dépenses", amount: totalExpenses, color: AppDesign.expense, icon: "arrow.up.circle.fill")
            }
            if profile.showEpargne {
                HStack(spacing: 12) {
                    summaryTile(title: "Épargne", amount: totalSavings, color: totalSavings >= 0 ? AppDesign.accent : AppDesign.brickRed, icon: "banknote.fill")
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Image(systemName: "percent")
                                .font(.caption)
                                .foregroundStyle(AppDesign.accent)
                            Text("Taux d'épargne")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        let goal = savingsGoalFraction
                        Text(String(format: "%.0f %%", savingsRate * 100))
                            .font(.title3)
                            .fontWeight(.semibold)
                            .foregroundStyle(savingsRate >= goal ? AppDesign.accent : savingsRate >= 0 ? AppDesign.orange : AppDesign.brickRed)
                        Text(savingsRate >= goal ? "Objectif atteint" : savingsRate >= goal * 0.5 ? "En bonne voie" : savingsRate >= 0 ? "À renforcer" : "Déficit")
                            .font(.caption2)
                            .foregroundStyle(savingsRate >= goal ? AppDesign.accent : savingsRate >= 0 ? AppDesign.orange : AppDesign.brickRed)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppDesign.accent.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }

    private func summaryTile(title: String, amount: Double, color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Text(amount.currencyFormatted)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundStyle(color)
                .blur(radius: maskAmounts ? 12 : 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
    }

    private var barChartSection: some View {
        VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
            Text("Revenus et dépenses par mois")
                .font(.headline)
                .fontWeight(.semibold)

            VStack {
                Chart {
                    ForEach(monthlyRowsWithData) { row in
                        BarMark(
                            x: .value("Mois", row.label),
                            y: .value("Revenus", row.income),
                            width: .ratio(0.4)
                        )
                        .foregroundStyle(AppDesign.accent.opacity(0.8))
                        .position(by: .value("Type", "Revenus"))

                        BarMark(
                            x: .value("Mois", row.label),
                            y: .value("Dépenses", row.expenses),
                            width: .ratio(0.4)
                        )
                        .foregroundStyle(AppDesign.expense.opacity(0.8))
                        .position(by: .value("Type", "Dépenses"))
                    }
                    
                    if profile.showEpargne && monthlyRowsWithData.count > 0 {
                        let avgBaseIncome = monthlyRowsWithData.reduce(0) { $0 + $1.baseIncome } / Double(monthlyRowsWithData.count)
                        RuleMark(y: .value("Objectif", avgBaseIncome * savingsGoalFraction))
                            .foregroundStyle(AppDesign.accent.opacity(0.4))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 5]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Objectif \(Int(savingsGoalFraction * 100))%")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(AppDesign.accent)
                                    .padding(2)
                            }
                    }
                }
                .frame(height: 200)
                .chartXAxis {
                    AxisMarks(values: .automatic) { _ in
                        AxisGridLine(stroke: ChartStyle.gridStroke)
                            .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity))
                        AxisValueLabel()
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(.gray.opacity(ChartStyle.gridOpacity * 0.7))
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(v.compactChartCurrency)
                                    .font(.caption2)
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .cardShadow()
        }
    }

    // MARK: - Tableau mensuel
    private var monthTableSection: some View {
        let showEpargne = profile.showEpargne && monthlyRowsWithData.contains { $0.epargneEndOfMonth != nil }
        let colW: CGFloat = 60
        return VStack(alignment: .leading, spacing: 12) {
            Text("Détail mensuel")
                .font(.headline)
                .fontWeight(.semibold)

            HStack {
                Text("Mois")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(width: 50, alignment: .leading)
                Spacer(minLength: 4)
                Text("Revenus")
                    .font(.caption)
                    .foregroundStyle(AppDesign.accent)
                    .frame(width: colW, alignment: .trailing)
                Text("Dépenses")
                    .font(.caption)
                    .foregroundStyle(AppDesign.titleColor)
                    .frame(width: colW, alignment: .trailing)
                if showEpargne {
                    Text("Épargne")
                        .font(.caption)
                        .foregroundStyle(AppDesign.accent)
                        .frame(width: colW, alignment: .trailing)
                }
                if profile.showEpargne {
                    Text("%")
                        .font(.caption)
                        .foregroundStyle(AppDesign.accent)
                        .frame(width: 32, alignment: .trailing)
                }
                Text("Net")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(width: colW, alignment: .trailing)
            }
            .padding(.bottom, 2)

            VStack(spacing: 0) {
                ForEach(monthlyRowsWithData) { row in
                    let net = row.income - row.expenses
                    HStack {
                        Text(row.label)
                            .font(.subheadline)
                            .frame(width: 50, alignment: .leading)
                        Spacer(minLength: 4)
                        Text(row.income > 0 ? row.income.currencyFormatted : "—")
                            .font(.caption)
                            .foregroundStyle(AppDesign.accent)
                            .frame(width: colW, alignment: .trailing)
                            .blur(radius: maskAmounts ? 12 : 0)
                        Text(row.expenses > 0 ? row.expenses.currencyFormatted : "—")
                            .font(.caption)
                            .foregroundStyle(AppDesign.titleColor)
                            .frame(width: colW, alignment: .trailing)
                            .blur(radius: maskAmounts ? 12 : 0)
                        if showEpargne {
                            Text(row.epargneEndOfMonth.map { $0.currencyFormatted } ?? "—")
                                .font(.caption)
                                .foregroundStyle(AppDesign.accent)
                                .frame(width: colW, alignment: .trailing)
                                .blur(radius: maskAmounts ? 12 : 0)
                        }
                        if profile.showEpargne {
                            Text(String(format: "%.0f%%", row.savingsRate * 100))
                                .font(.caption2)
                                .foregroundStyle(row.savingsRate >= savingsGoalFraction ? AppDesign.accent : row.savingsRate >= 0 ? AppDesign.bodyColor : AppDesign.brickRed)
                                .frame(width: 32, alignment: .trailing)
                        }
                        Text(net.currencyFormatted)
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(net >= 0 ? AppDesign.accent : AppDesign.brickRed)
                            .frame(width: colW, alignment: .trailing)
                            .blur(radius: maskAmounts ? 12 : 0)
                    }
                    .padding(.vertical, 7)
                    if row.id != monthlyRowsWithData.last?.id {
                        Divider().opacity(0.4)
                    }
                }
            }

            Divider()
            HStack {
                Text("Total")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(width: 50, alignment: .leading)
                Spacer(minLength: 4)
                Text(totalIncome.currencyFormatted)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.accent)
                    .frame(width: colW, alignment: .trailing)
                    .blur(radius: maskAmounts ? 12 : 0)
                Text(totalExpenses.currencyFormatted)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                    .frame(width: colW, alignment: .trailing)
                    .blur(radius: maskAmounts ? 12 : 0)
                if showEpargne {
                    let lastSnap = epargneSnapshots.last {
                        Calendar.current.component(.year, from: $0.date) <= selectedYear
                    }
                    Text(lastSnap.map { $0.total.currencyFormatted } ?? "—")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.accent)
                        .frame(width: colW, alignment: .trailing)
                        .blur(radius: maskAmounts ? 12 : 0)
                }
                Text(totalSavings.currencyFormatted)
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(totalSavings >= 0 ? AppDesign.accent : AppDesign.brickRed)
                    .frame(width: colW, alignment: .trailing)
                    .blur(radius: maskAmounts ? 12 : 0)
            }
            .padding(.top, 4)
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }

    // MARK: - Dépenses par catégorie (cliquables)
    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Dépenses par catégorie")
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                Text(totalExpenses.currencyFormatted)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 12 : 0)
            }
            VStack(spacing: 0) {
                ForEach(expensesByCategory, id: \.name) { item in
                    let pct = totalExpenses > 0 ? item.amount / totalExpenses : 0
                    NavigationLink {
                        AnnualCategoryDetailView(
                            year: selectedYear,
                            categoryName: item.name,
                            categoryColor: item.color,
                            categoryIcon: item.icon
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(item.color.opacity(0.15))
                                        .frame(width: 28, height: 28)
                                    Image(systemName: item.icon.isEmpty ? "tag.fill" : item.icon)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(item.color)
                                }
                                Text(item.name)
                                    .font(.subheadline)
                                    .foregroundStyle(AppDesign.titleColor)
                                Spacer()
                                Text(item.amount.currencyFormatted)
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(AppDesign.titleColor)
                                    .blur(radius: maskAmounts ? 12 : 0)
                                Text(pct > 0 && pct < 0.01 ? "< 1%" : String(format: "%.0f%%", pct * 100))
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.captionColor)
                                    .frame(width: 36, alignment: .trailing)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                        .fill(AppDesign.titleColor.opacity(0.07))
                                        .frame(height: 6)
                                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                        .fill(item.color.opacity(0.85))
                                        .frame(width: geo.size.width * CGFloat(pct), height: 6)
                                }
                            }
                            .frame(height: 6)
                        }
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if item.name != expensesByCategory.last?.name {
                        Divider().opacity(0.4)
                    }
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.largeTitle)
                .foregroundStyle(AppDesign.captionColor)
            Text("Aucune donnée pour \(String(selectedYear))")
                .font(.headline)
            Text("Les transactions de cette année apparaîtront ici.")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    // MARK: - Helpers
    private static let monthLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "MMM"
        return f
    }()

    private func monthLabel(month: Int) -> String {
        var comps = DateComponents()
        comps.year = selectedYear
        comps.month = month
        comps.day = 1
        let date = Calendar.current.date(from: comps) ?? Date()
        return Self.monthLabelFormatter.string(from: date).capitalized
    }

    private func loadSnapshots() {
        let cal = Calendar.current

        var startComps = DateComponents()
        startComps.year = selectedYear - 1
        startComps.month = 12
        startComps.day = 1
        let fetchStart = cal.date(from: startComps) ?? Date()

        var endComps = DateComponents()
        endComps.year = selectedYear + 1
        endComps.month = 2
        endComps.day = 1
        let fetchEnd = cal.date(from: endComps) ?? Date()

        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= fetchStart && t.date < fetchEnd && !t.isHidden
                    && (t.bankTransactionStatus ?? "") != "OTHR"
                    && (t.bankTransactionStatus ?? "") != "PDNG"
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 6000
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        snapshots = fetched.map { tx in
            let splitCategoryAmounts = tx.splitItems.compactMap { split -> (name: String, colorHex: String, icon: String, amount: Double)? in
                guard let cat = split.category else { return nil }
                return (name: cat.name, colorHex: cat.colorHex, icon: cat.icon, amount: split.amount)
            }
            return ChartTransactionSnapshot(
                date: tx.date,
                amount: tx.amount,
                type: tx.type,
                isHidden: tx.isHidden,
                accountIsSavings: tx.account?.isSavings ?? false,
                categoryName: tx.category?.name,
                categoryColorHex: tx.category?.colorHex,
                categoryIcon: tx.category?.icon,
                incomeSourceRaw: tx.incomeSource?.rawValue,
                isSavingsWithdrawal: tx.isSavingsWithdrawal,
                countsAsIncomeInTotals: tx.countsAsIncomeInTotals,
                splitCategoryAmounts: splitCategoryAmounts
            )
        }
    }
}

// MARK: - Données mensuelles du bilan annuel

private struct AnnualMonth: Identifiable {
    var id: String { label }
    let label: String
    let income: Double
    let expenses: Double
    let baseIncome: Double
    let epargneEndOfMonth: Double?
    let savings: Double
    let savingsRate: Double
}

// MARK: - Détail transactions d'une catégorie pour une année (Bilan annuel)

struct AnnualCategoryDetailView: View {
    let year: Int
    let categoryName: String
    let categoryColor: Color
    let categoryIcon: String

    @Environment(\.modelContext) private var modelContext
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @State private var transactions: [Transaction] = []
    @State private var transactionToEdit: Transaction?

    @State private var cachedTotal: Double = 0
    @State private var cachedTransactionsByDay: [(date: Date, txs: [Transaction])] = []

    private func recomputeAnnualCategoryCaches() {
        cachedTotal = transactions.filter { !$0.isHidden }.reduce(0) { $0 + $1.amount }
        let cal = Calendar.current
        let grouped = Dictionary(grouping: transactions) { cal.startOfDay(for: $0.date) }
        cachedTransactionsByDay = grouped.map { (date: $0.key, txs: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(categoryColor.opacity(0.15)).frame(width: 44, height: 44)
                            Image(systemName: categoryIcon.isEmpty ? "tag.fill" : categoryIcon)
                                .foregroundStyle(categoryColor).font(.system(size: 18))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(categoryName).font(.headline).fontWeight(.semibold)
                            Text("\(transactions.count) transaction\(transactions.count > 1 ? "s" : "")")
                                .font(.subheadline).foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Text(cachedTotal.currencyFormatted).font(.title3).fontWeight(.bold).foregroundStyle(categoryColor)
                        .blur(radius: maskAmounts ? 12 : 0)
                    }
                    .padding(.vertical, 4)
                }
                if transactions.isEmpty {
                    Section {
                        Text("Aucune transaction dans cette catégorie pour \(String(year)).")
                            .font(.subheadline).foregroundStyle(AppDesign.captionColor)
                    }
                } else {
                    ForEach(cachedTransactionsByDay, id: \.date) { group in
                        Section {
                            ForEach(group.txs) { tx in
                                TransactionRowView(transaction: tx)
                                    .contentShape(Rectangle())
                                    .onTapGesture { transactionToEdit = tx }
                            }
                        } header: {
                            Text(SharedFormatters.dayFormatter.string(from: group.date).capitalized)
                                .font(.caption).fontWeight(.semibold).foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle(categoryName)
        .appPageHeader()
        .onAppear { fetchTransactions() }
        .sheet(item: $transactionToEdit) { t in
            AddTransactionView(transaction: t).onDisappear { fetchTransactions() }
        }
    }

    private func fetchTransactions() {
        var startComps = DateComponents(); startComps.year = year; startComps.month = 1; startComps.day = 1
        let start = Calendar.current.date(from: startComps) ?? Date()
        var endComps = DateComponents(); endComps.year = year + 1; endComps.month = 1; endComps.day = 1
        let end = Calendar.current.date(from: endComps) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end && !t.isHidden
                    && (t.bankTransactionStatus ?? "") != "OTHR"
                    && (t.bankTransactionStatus ?? "") != "PDNG"
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 2000
        let all = (try? modelContext.fetch(descriptor)) ?? []
        transactions = all.filter { $0.category?.name == categoryName && $0.type == .expense && !$0.isHidden }
        recomputeAnnualCategoryCaches()
    }
}

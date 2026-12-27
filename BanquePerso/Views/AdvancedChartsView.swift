import SwiftUI
import SwiftData
import Charts

// MARK: - Évolution du solde dans le temps

/// Graphique de l'évolution du solde cumulé des comptes au fil du temps.
struct BalanceEvolutionView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Account.sortOrder) private var accounts: [Account]

    @State private var dataPoints: [BalancePoint] = []
    @State private var selectedPeriodMonths: Int = 6

    struct BalancePoint: Identifiable {
        let id = UUID()
        let date: Date
        let balance: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Évolution du solde")
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                Picker("Période", selection: $selectedPeriodMonths) {
                    Text("3 mois").tag(3)
                    Text("6 mois").tag(6)
                    Text("12 mois").tag(12)
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }

            if dataPoints.count >= 2 {
                Chart {
                    ForEach(dataPoints) { point in
                        LineMark(
                            x: .value("Date", point.date),
                            y: .value("Solde", point.balance)
                        )
                        .foregroundStyle(AppDesign.accent)
                        .interpolationMethod(.catmullRom)

                        AreaMark(
                            x: .value("Date", point.date),
                            y: .value("Solde", point.balance)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [AppDesign.accent.opacity(0.3), AppDesign.accent.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(v.compactChartCurrency)
                                    .font(.caption2)
                            }
                        }
                        AxisGridLine()
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { value in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                        AxisGridLine()
                    }
                }
                .frame(height: 200)
            } else {
                Text("Données insuffisantes pour ce graphique")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
        .onAppear { computeBalancePoints() }
        .onChange(of: selectedPeriodMonths) { computeBalancePoints() }
    }

    private func computeBalancePoints() {
        let cal = Calendar.current
        let endDate = Date()
        guard let startDate = cal.date(byAdding: .month, value: -selectedPeriodMonths, to: endDate) else { return }

        var txDesc = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date)])
        txDesc.fetchLimit = 5_000
        let allTx = (try? modelContext.fetch(txDesc)) ?? []
        let relevantTx = allTx.filter { !$0.isHidden && !$0.isPendingBankBooking && $0.date >= startDate && $0.date <= endDate }

        // Calculer le solde initial (somme de toutes les tx avant startDate)
        let priorTx = allTx.filter { !$0.isHidden && !$0.isPendingBankBooking && $0.date < startDate }
        var runningBalance = priorTx.reduce(0.0) { sum, tx in
            sum + (tx.type == .income ? tx.amount : -tx.amount)
        }

        // Grouper par jour
        let grouped = Dictionary(grouping: relevantTx) { tx in
            cal.startOfDay(for: tx.date)
        }

        var points: [BalancePoint] = []
        var currentDate = cal.startOfDay(for: startDate)

        while currentDate <= endDate {
            if let dayTxs = grouped[currentDate] {
                for tx in dayTxs {
                    runningBalance += tx.type == .income ? tx.amount : -tx.amount
                }
            }
            // Un point par semaine pour éviter la surcharge
            let weekday = cal.component(.weekday, from: currentDate)
            if weekday == 2 || currentDate == cal.startOfDay(for: startDate) || cal.isDateInToday(currentDate) {
                points.append(BalancePoint(date: currentDate, balance: runningBalance))
            }
            currentDate = cal.date(byAdding: .day, value: 1, to: currentDate) ?? currentDate.addingTimeInterval(86400)
        }

        dataPoints = points
    }
}

// MARK: - Tendances des dépenses par catégorie

/// Graphique montrant l'évolution des dépenses par catégorie sur plusieurs mois.
struct CategoryTrendsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "MMM"
        return f
    }()

    @State private var trendData: [CategoryTrendData] = []

    struct CategoryTrendData: Identifiable {
        let id = UUID()
        let categoryName: String
        let color: Color
        let monthlyAmounts: [(month: String, amount: Double)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tendances par catégorie")
                .font(.headline)
                .fontWeight(.semibold)

            if trendData.isEmpty {
                Text("Pas assez de données")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                ForEach(trendData) { trend in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(trend.categoryName)
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Spacer()
                            let total = trend.monthlyAmounts.reduce(0) { $0 + $1.amount }
                            let avg = trend.monthlyAmounts.isEmpty ? 0 : total / Double(trend.monthlyAmounts.count)
                            Text("moy. \(avg.currencyFormatted)/mois")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }

                        Chart {
                            ForEach(trend.monthlyAmounts.indices, id: \.self) { i in
                                let entry = trend.monthlyAmounts[i]
                                BarMark(
                                    x: .value("Mois", entry.month),
                                    y: .value("Montant", entry.amount)
                                )
                                .foregroundStyle(trend.color.opacity(0.7))
                                .cornerRadius(AppDesign.smallCornerRadius)
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { value in
                                AxisValueLabel {
                                    if let v = value.as(Double.self) {
                                        Text(v.compactChartCurrency)
                                            .font(.caption2)
                                    }
                                }
                            }
                        }
                        .frame(height: 80)
                    }
                    .padding(12)
                    .background(trend.color.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
        .onAppear { computeTrends() }
    }

    private func computeTrends() {
        let monthCount = 6

        // Construire les périodes dynamiques depuis le profil source (si ancré)
        let salaryDetectionContext = profileManager.modelContextForSalaryPeriodDetection
        let allPeriods = SalaryDetection.latestPeriods(
            limit: monthCount,
            from: salaryDetectionContext,
            salaryDay: salaryDay,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        
        // On les veut chronologiques pour le graphique
        let periods = allPeriods.reversed().map { (start: $0.start, end: $0.end, label: $0.label) }

        guard let earliest = periods.first?.start, let latest = periods.last?.end else { return }
        var trendDesc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= earliest && t.date < latest && !t.isHidden
        })
        trendDesc.fetchLimit = 3_000
        let allTx = (try? modelContext.fetch(trendDesc)) ?? []
        let expenses = allTx.filter {
            $0.type == .expense && $0.category != nil && !$0.isPendingBankBooking
        }

        // Single-pass bucketing : catégorie × période en une seule itération sur expenses.
        struct CatBucket {
            var total: Double = 0
            var color: Color = .gray
            var byPeriod: [Double]
        }

        let periodCount = periods.count
        var buckets: [String: CatBucket] = [:]

        for tx in expenses {
            let catName = tx.category!.name
            let periodIndex = periods.firstIndex(where: { tx.date >= $0.start && tx.date < $0.end })
            var bucket = buckets[catName] ?? CatBucket(byPeriod: Array(repeating: 0, count: periodCount))
            if bucket.color == .gray, let c = tx.category?.color { bucket.color = c }
            bucket.total += tx.amount
            if let idx = periodIndex { bucket.byPeriod[idx] += tx.amount }
            buckets[catName] = bucket
        }

        let topCats = buckets.sorted { $0.value.total > $1.value.total }.prefix(5)

        trendData = topCats.map { (catName, bucket) in
            let monthly = periods.enumerated().map { (i, period) in
                (month: period.label, amount: bucket.byPeriod[i])
            }
            return CategoryTrendData(categoryName: catName, color: bucket.color, monthlyAmounts: monthly)
        }
    }
}

// MARK: - Comparaison mois à mois

/// Compare les dépenses du mois en cours avec le mois précédent.
struct MonthComparisonView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }

    @State private var currentMonthExpenses: Double = 0
    @State private var previousMonthExpenses: Double = 0
    @State private var currentCategories: [(name: String, color: Color, amount: Double)] = []
    @State private var previousCategories: [(name: String, color: Color, amount: Double)] = []

    private var difference: Double { currentMonthExpenses - previousMonthExpenses }
    private var percentChange: Double? {
        guard previousMonthExpenses > 0 else { return nil }
        return difference / previousMonthExpenses * 100
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Comparaison mensuelle")
                .font(.headline)
                .fontWeight(.semibold)

            // Totaux
            HStack(spacing: 16) {
                VStack(spacing: 4) {
                    Text("Mois en cours")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                    Text(currentMonthExpenses.currencyFormatted)
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(AppDesign.titleColor)
                }
                .frame(maxWidth: .infinity)

                VStack(spacing: 4) {
                    Text("Mois précédent")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                    Text(previousMonthExpenses.currencyFormatted)
                        .font(.title3)
                        .fontWeight(.bold)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
            }

            // Différence
            if let pct = percentChange {
                HStack(spacing: 6) {
                    Image(systemName: difference >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption)
                    Text("\(difference >= 0 ? "+" : "")\(difference.currencyFormatted) (\(String(format: "%+.1f%%", pct)))")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .foregroundStyle(difference <= 0 ? AppDesign.accent : AppDesign.orange)
                .frame(maxWidth: .infinity)
            }

            // Détail par catégorie
            if !currentCategories.isEmpty {
                Divider()
                Text("Par catégorie")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)

                ForEach(currentCategories, id: \.name) { cat in
                    let prev = previousCategories.first { $0.name == cat.name }?.amount ?? 0
                    let diff = cat.amount - prev
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(cat.color)
                                .frame(width: 8, height: 8)
                            Text(cat.name)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(cat.amount.currencyFormatted)
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(AppDesign.titleColor)
                            .frame(minWidth: 76, alignment: .trailing)
                            .multilineTextAlignment(.trailing)

                        // Toujours 3 colonnes : sans ligne du mois précédent (prev == 0), l’écart était masqué
                        // et SwiftUI décalait le montant courant à la place de la variation (ex. Coiffeur).
                        Group {
                            if prev > 0 {
                                Text(diff >= 0 ? "+\(Int(diff))€" : "\(Int(diff))€")
                                    .font(.caption2)
                                    .foregroundStyle(diff <= 0 ? AppDesign.accent : AppDesign.orange)
                            } else if cat.amount > 0 {
                                Text("nouveau")
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .foregroundStyle(AppDesign.accent)
                            } else {
                                Text("—")
                                    .font(.caption2)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }
                        .frame(width: 52, alignment: .trailing)
                    }
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
        .onAppear { compute() }
    }

    private func compute() {
        let now = Date()
        let salaryDetectionContext = profileManager.modelContextForSalaryPeriodDetection
        let cachedDates = SalaryDetection.monthPeriodStartDates(
            from: salaryDetectionContext,
            salaryDay: salaryDay,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        
        guard let currentStart = cachedDates.first else { return }
        let currentEndExclusive = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now
        let previousStart = cachedDates.count > 1 ? cachedDates[1] : Calendar.current.date(byAdding: .month, value: -1, to: currentStart) ?? currentStart

        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= previousStart && t.date < currentEndExclusive && !t.isHidden
                    && (t.bankTransactionStatus ?? "") != "OTHR"
                    && (t.bankTransactionStatus ?? "") != "PDNG"
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 2000
        let allTx = (try? modelContext.fetch(descriptor)) ?? []
        let current = allTx.filter { $0.type == .expense && !$0.isHidden && $0.date >= currentStart && $0.date < currentEndExclusive }
        let previous = allTx.filter { $0.type == .expense && !$0.isHidden && $0.date >= previousStart && $0.date < currentStart }

        currentMonthExpenses = current.reduce(0) { $0 + $1.amount }
        previousMonthExpenses = previous.reduce(0) { $0 + $1.amount }

        func categorize(_ txs: [Transaction]) -> [(name: String, color: Color, amount: Double)] {
            let grouped = Dictionary(grouping: txs.filter { $0.category != nil }) { $0.category!.name }
            return grouped.map { name, txs in
                (name: name, color: txs.first?.category?.color ?? .gray, amount: txs.reduce(0) { $0 + $1.amount })
            }.sorted { $0.amount > $1.amount }
        }

        currentCategories = categorize(current)
        previousCategories = categorize(previous)
    }
}

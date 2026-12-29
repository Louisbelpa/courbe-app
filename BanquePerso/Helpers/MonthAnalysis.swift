import Foundation
import SwiftData

/// Résumé d'un mois (de salaire à salaire) pour l'écran Analyse en courbe.
struct MonthAnalysis: Identifiable, Sendable {
    struct Income: Identifiable, Sendable {
        let source: IncomeSource
        let amount: Double
        var id: String { source.rawValue }
    }

    let start: Date
    let end: Date
    let income: Double
    let expenses: Double
    let baseIncome: Double
    let savings: Double
    /// Solde des comptes courants à la fin de la période.
    let closingBalance: Double
    let categories: [AnalyticsViewModel.ExpenseCategoryBucket]
    let incomes: [Income]
    /// Un point par jour, du début du mois à sa fin (ou à aujourd'hui) : dépensé et reçu depuis le début, solde du soir.
    let spentByDay: [Double]
    let receivedByDay: [Double]
    let balanceByDay: [Double]

    func date(_ day: Int) -> Date { Calendar.current.date(byAdding: .day, value: day, to: start) ?? start }

    var id: Date { start }
    var rest: Double { income - expenses }
    var savingsRate: Double { baseIncome > 0 ? min(1, savings / baseIncome) : 0 }
    var isEmpty: Bool { income == 0 && expenses == 0 }
}

extension MonthAnalysis {
    /// Derniers mois du profil, de salaire à salaire.
    @MainActor
    static func load(for profile: UserProfile, profileManager: ProfileManager, balance: Double) async -> [MonthAnalysis] {
        let source = profileManager.salaryPeriodDetectionProfile(for: profile)
        let salaryDay = profileManager.effectiveSalaryDay(for: profile)
        let dates = SalaryDetection.monthPeriodStartDates(
            from: profileManager.containerFor(source).mainContext,
            salaryDay: salaryDay,
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profile)
        )
        return await load(
            container: profileManager.containerFor(profile),
            ranges: ranges(salaryDates: dates, salaryDay: salaryDay, count: 36),
            currentBalance: balance
        )
    }

    static func load(container: ModelContainer, ranges: [(start: Date, end: Date)], currentBalance: Double) async -> [MonthAnalysis] {
        guard let first = ranges.first else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let snapshots = AnalyticsViewModel.chartSnapshots(
                in: ModelContext(container), start: first.start, end: .distantFuture, limit: 12_000
            )
            return build(snapshots: snapshots, ranges: ranges, currentBalance: currentBalance)
        }.value
    }

    /// Mêmes calculs que l'écran Statistiques (`AnalyticsViewModel`), mois par mois. Les mois d'avant l'historique sont retirés.
    static func build(
        snapshots: [ChartTransactionSnapshot],
        ranges: [(start: Date, end: Date)],
        currentBalance: Double,
        now: Date = Date()
    ) -> [MonthAnalysis] {
        var months: [MonthAnalysis] = []
        var closing = currentBalance
        for range in ranges.reversed() {
            let inside = snapshots.filter { $0.date >= range.start && $0.date < range.end }
            let raw = AnalyticsViewModel.computeDerivedDataRaw(
                snapshots: inside, periodRanges: [range], selectedPeriodDateRange: range, livretByPeriodStart: [:]
            )
            let totals = raw.monthlyData.first
            let received = inside.filter { $0.type == .income && !$0.isHidden && $0.countsAsIncomeInTotals }
            let incomes = Dictionary(grouping: received) { IncomeSource(rawValue: $0.incomeSourceRaw ?? "") ?? .other }
                .map { Income(source: $0.key, amount: $0.value.reduce(0) { $0 + $1.amount }) }
                .sorted { $0.amount > $1.amount }
            // Une opération masquée est hors des totaux, mais l'argent a bien bougé sur le compte.
            let moved = inside.filter { !$0.accountIsSavings && !$0.accountIsHidden }
            let last = lastDay(start: range.start, end: range.end, now: now)
            let moves = byDay(moved, start: range.start, last: last) { $0.type == .income ? $0.amount : -$0.amount }
            var balances = [Double](repeating: closing, count: last + 1)
            for day in stride(from: last - 1, through: 0, by: -1) { balances[day] = balances[day + 1] - moves[day + 1] }
            let spent = inside.filter { $0.type == .expense && !$0.isHidden }
            months.append(MonthAnalysis(
                start: range.start,
                end: range.end,
                income: totals?.income ?? 0,
                expenses: totals?.expenses ?? 0,
                baseIncome: totals?.baseIncome ?? 0,
                savings: totals?.savings ?? 0,
                closingBalance: (closing * 100).rounded() / 100,
                categories: raw.expensesByCategory,
                incomes: incomes,
                spentByDay: runningTotal(byDay(spent, start: range.start, last: last, \.amount)),
                receivedByDay: runningTotal(byDay(received, start: range.start, last: last, \.amount)),
                balanceByDay: balances.map { ($0 * 100).rounded() / 100 }
            ))
            closing -= moves.reduce(0, +)
        }
        return Array(months.reversed().drop { $0.isEmpty })
    }

    /// Numéro du dernier jour affiché : la veille du mois suivant, ou aujourd'hui.
    private static func lastDay(start: Date, end: Date, now: Date) -> Int {
        max(0, end > now ? RecurrenceCalendar.days(from: start, to: now) : RecurrenceCalendar.days(from: start, to: end) - 1)
    }

    private static func byDay(
        _ operations: [ChartTransactionSnapshot], start: Date, last: Int, _ amount: (ChartTransactionSnapshot) -> Double
    ) -> [Double] {
        var values = [Double](repeating: 0, count: last + 1)
        for operation in operations {
            values[min(last, max(0, RecurrenceCalendar.days(from: start, to: operation.date)))] += amount(operation)
        }
        return values
    }

    private static func runningTotal(_ values: [Double]) -> [Double] {
        var total = 0.0
        return values.map { total += $0; return total }
    }

    /// Périodes de salaire à salaire, sinon mois calendaires (même règle que l'écran Statistiques).
    static func ranges(salaryDates: [Date], salaryDay: Int, count: Int, now: Date = Date()) -> [(start: Date, end: Date)] {
        if !salaryDates.isEmpty {
            let starts = Array(salaryDates.prefix(count).reversed())
            return starts.enumerated().map { index, start in
                (start, index + 1 < starts.count ? starts[index + 1] : .distantFuture)
            }
        }
        var start = now.startOfSalaryPeriod(salaryDay: salaryDay)
        var list: [(start: Date, end: Date)] = []
        for _ in 0..<count {
            list.append((start, start.endOfSalaryPeriod(salaryDay: salaryDay)))
            start = Calendar.current.date(byAdding: .month, value: -1, to: start) ?? start
        }
        return list.reversed()
    }
}

/// Moyennes et repères sur plusieurs mois (mêmes formules que l'écran Statistiques).
struct MonthStatistics {
    let averageIncome: Double
    let averageExpenses: Double
    let averageSavings: Double
    let savingsRate: Double
    /// Évolution des dépenses entre la première et la seconde moitié (0,1 = +10 %).
    let expenseTrend: Double
    let best: MonthAnalysis?
    let heaviest: MonthAnalysis?
    /// Dépenses moyennes par catégorie, de la plus grosse à la plus petite.
    let categories: [(name: String, amount: Double)]

    init(_ months: [MonthAnalysis]) {
        func average(_ values: [Double]) -> Double {
            let used = values.filter { $0 > 0 }
            return used.isEmpty ? 0 : used.reduce(0, +) / Double(used.count)
        }
        averageIncome = average(months.map(\.income))
        averageExpenses = average(months.map(\.expenses))
        averageSavings = months.isEmpty ? 0 : months.reduce(0) { $0 + $1.savings } / Double(months.count)
        let base = average(months.map(\.baseIncome))
        savingsRate = base > 0 ? min(1, averageSavings / base) : 0
        let half = months.count / 2
        let before = months.prefix(half).reduce(0) { $0 + $1.expenses }
        let after = months.suffix(half).reduce(0) { $0 + $1.expenses }
        expenseTrend = before > 0 ? (after - before) / before : 0
        best = months.max { $0.rest < $1.rest }
        heaviest = months.max { $0.expenses < $1.expenses }
        categories = MonthStatistics.totals(months).map { ($0.name, $0.amount / Double(max(1, months.count))) }
    }

    /// Dépenses par catégorie, tous mois confondus.
    static func totals(_ months: [MonthAnalysis]) -> [(name: String, amount: Double)] {
        var sums: [String: Double] = [:]
        for bucket in months.flatMap(\.categories) { sums[bucket.name, default: 0] += bucket.amount }
        return sums.map { (name: $0.key, amount: $0.value) }.sorted { $0.amount > $1.amount }
    }
}

extension BalanceTimeline {
    /// Solde jour par jour d'un mois terminé, reconstitué en remontant depuis le solde actuel.
    static func loadPast(
        container: ModelContainer, start: Date, end: Date, currentBalance: Double, accountIds: Set<UUID>
    ) async -> BalanceTimeline {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let tomorrow = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86_400)
            var descriptor = FetchDescriptor<Transaction>(
                predicate: #Predicate<Transaction> { $0.date >= start && $0.date < tomorrow }
            )
            descriptor.relationshipKeyPathsForPrefetching = [\.account, \.category]
            var closing = currentBalance
            var past: [Past] = []
            do {
                for tx in try context.fetch(descriptor) where !tx.isPendingBankBooking {
                    if let account = tx.account, !accountIds.contains(account.id) { continue }
                    let amount = tx.type == .income ? tx.amount : -tx.amount
                    guard tx.date < end else {
                        closing -= amount
                        continue
                    }
                    past.append(Past(
                        id: tx.id, date: tx.date, title: tx.listDisplayTitle,
                        detail: tx.category?.name ?? (tx.type == .income ? tx.incomeSource?.label ?? "" : "Sans catégorie"),
                        amount: amount, isHidden: tx.isHidden
                    ))
                }
            } catch {
                AppLogger.data.error("Mois passé : lecture impossible — \(error.localizedDescription)")
            }
            return BalanceTimeline(pastStart: start, end: end, closingBalance: closing, past: past)
        }.value
    }
}

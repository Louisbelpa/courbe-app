import Foundation
import SwiftData
import SwiftUI

/// ViewModel pour ChartsView : extrait les fonctions de chargement et de calcul
/// (salary dates, transactions, données mensuelles, livrets, cache dérivé).
/// Les @Query et @State restent dans la vue ; le ViewModel réduit la taille
/// du type et accélère le type-checker.
@MainActor
@Observable
final class AnalyticsViewModel {
    nonisolated private static func isSalaryCategory(_ name: String) -> Bool {
        name.localizedCaseInsensitiveContains("salaire")
    }

    nonisolated private static func salaryCategoryAmount(for snap: ChartTransactionSnapshot) -> Double {
        guard snap.type == .income, !snap.isHidden else { return 0 }
        if snap.incomeSourceRaw == IncomeSource.salary.rawValue { return snap.amount }
        if !snap.splitCategoryAmounts.isEmpty {
            return snap.splitCategoryAmounts.reduce(0) { acc, split in
                isSalaryCategory(split.name) ? acc + split.amount : acc
            }
        }
        let name = snap.categoryName ?? ""
        return isSalaryCategory(name) ? snap.amount : 0
    }

    struct ExpenseCategoryBucket: Sendable {
        let name: String
        let icon: String
        let colorHex: String
        let amount: Double
    }

    struct DerivedDataRaw: Sendable {
        var monthlyData: [MonthlyData] = []
        var expensesByCategory: [ExpenseCategoryBucket] = []
        var averageMonthlySavingsCategory: Double = 0
    }

    // MARK: - Salary Dates

    /// Met à jour le cache des dates de salaire (même logique que DashboardViewModel).
    func refreshSalaryDatesCache(context: ModelContext, salaryDay: Int = 1, defaultsProfileId: UUID) -> [Date] {
        SalaryDetection.monthPeriodStartDates(from: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
    }

    // MARK: - Chart Transactions

    /// Charge les transactions de la plage et retourne des snapshots légers (sans référence SwiftData).
    func loadChartTransactions(context: ModelContext, start: Date, end: Date) -> [ChartTransactionSnapshot] {
        Self.chartSnapshots(in: context, start: start, end: end)
    }

    /// Utilisable hors du thread principal, dans un contexte dédié.
    nonisolated static func chartSnapshots(in context: ModelContext, start: Date, end: Date, limit: Int = 5_000) -> [ChartTransactionSnapshot] {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        guard let fetched = try? context.fetch(descriptor) else { return [] }
        // Aligné accueil / bilan : pas d’agrégats « à venir » (PDNG, OTHR) dans les graphiques.
        let bookedOnly = fetched.filter { !$0.isPendingBankBooking }
        return bookedOnly.map { tx in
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
                accountIsHidden: tx.account?.isHidden ?? false,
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

    // MARK: - Derived Cache

    struct DerivedData {
        var monthlyData: [MonthlyData] = []
        var expensesByCategory: [(CategoryDisplay, Double)] = []
        var averageMonthlySavingsCategory: Double = 0
    }

    func computeDerivedDataAsync(
        snapshots: [ChartTransactionSnapshot],
        periodRanges: [(start: Date, end: Date)],
        selectedPeriodDateRange: (start: Date, end: Date)?,
        livretByPeriodStart: [Date: Double]
    ) async -> DerivedData {
        let raw = await Task.detached(priority: .userInitiated) {
            Self.computeDerivedDataRaw(
                snapshots: snapshots,
                periodRanges: periodRanges,
                selectedPeriodDateRange: selectedPeriodDateRange,
                livretByPeriodStart: livretByPeriodStart
            )
        }.value
        return Self.mapRawToDerived(raw)
    }

    /// Recalcule les données dérivées à partir des snapshots (données mensuelles, catégories, épargne).
    func computeDerivedData(
        snapshots: [ChartTransactionSnapshot],
        periodRanges: [(start: Date, end: Date)],
        selectedPeriodDateRange: (start: Date, end: Date)?,
        livretByPeriodStart: [Date: Double]
    ) -> DerivedData {
        Self.mapRawToDerived(
            Self.computeDerivedDataRaw(
                snapshots: snapshots,
                periodRanges: periodRanges,
                selectedPeriodDateRange: selectedPeriodDateRange,
                livretByPeriodStart: livretByPeriodStart
            )
        )
    }

    private static func mapRawToDerived(_ raw: DerivedDataRaw) -> DerivedData {
        var result = DerivedData()
        result.monthlyData = raw.monthlyData
        result.averageMonthlySavingsCategory = raw.averageMonthlySavingsCategory
        result.expensesByCategory = raw.expensesByCategory.map { bucket in
            let color = Color(hex: bucket.colorHex) ?? .gray
            return (CategoryDisplay(name: bucket.name, color: color, icon: bucket.icon), bucket.amount)
        }
        return result
    }

    nonisolated static func computeDerivedDataRaw(
        snapshots: [ChartTransactionSnapshot],
        periodRanges: [(start: Date, end: Date)],
        selectedPeriodDateRange: (start: Date, end: Date)?,
        livretByPeriodStart: [Date: Double]
    ) -> DerivedDataRaw {
        let cal = Calendar.current
        let formatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "fr_FR")
            f.dateFormat = "MMM yyyy"
            return f
        }()
        var result = DerivedDataRaw()

        let sorted = snapshots.lazy.filter { !$0.isHidden }.sorted { $0.date < $1.date }
        var buckets = [[ChartTransactionSnapshot]](repeating: [], count: periodRanges.count)
        var periodIdx = 0
        for snap in sorted {
            while periodIdx < periodRanges.count && snap.date >= periodRanges[periodIdx].end {
                periodIdx += 1
            }
            guard periodIdx < periodRanges.count else { break }
            if snap.date >= periodRanges[periodIdx].start {
                buckets[periodIdx].append(snap)
            }
        }

        var savingsAmounts: [Double] = []
        result.monthlyData = periodRanges.enumerated().map { i, range in
            let txs = buckets[i]
            var income: Double = 0
            var expenses: Double = 0
            var savings: Double = 0
            var salaryOnly: Double = 0

            for snap in txs {
                if snap.type == .income {
                    if snap.countsAsIncomeInTotals { income += snap.amount }
                    salaryOnly += salaryCategoryAmount(for: snap)
                    if snap.isSavingsWithdrawal { savings -= snap.amount }
                } else if snap.type == .expense {
                    expenses += snap.amount
                    if !snap.splitCategoryAmounts.isEmpty {
                        for split in snap.splitCategoryAmounts {
                            if split.name.localizedCaseInsensitiveContains("pargne")
                                || split.name.localizedCaseInsensitiveContains("Livret")
                                || split.name.localizedCaseInsensitiveContains("PEA") {
                                savings += split.amount
                            }
                        }
                    } else {
                        let catName = snap.categoryName ?? ""
                        if catName.localizedCaseInsensitiveContains("pargne")
                            || catName.localizedCaseInsensitiveContains("Livret")
                            || catName.localizedCaseInsensitiveContains("PEA") {
                            savings += snap.amount
                        }
                    }
                }
            }

            let monthlySavings = max(0, savings)
            savingsAmounts.append(monthlySavings)
            let periodStartKey = cal.startOfDay(for: range.start)
            return MonthlyData(
                month: range.start,
                label: formatter.string(from: range.start).capitalized,
                income: income,
                expenses: expenses,
                baseIncome: salaryOnly,
                livretEndOfMonth: livretByPeriodStart[periodStartKey],
                savings: monthlySavings
            )
        }
        result.averageMonthlySavingsCategory = periodRanges.isEmpty ? 0 : savingsAmounts.reduce(0, +) / Double(periodRanges.count)

        guard let range = selectedPeriodDateRange else { return result }
        let selectedBucket: [ChartTransactionSnapshot]
        if let idx = periodRanges.firstIndex(where: { $0.start == range.start && $0.end == range.end }) {
            selectedBucket = buckets[idx]
        } else {
            selectedBucket = snapshots.filter { !$0.isHidden && $0.date >= range.start && $0.date < range.end }
        }

        struct CategoryGroupKey: Hashable {
            let name: String
            let icon: String
            let colorHex: String
        }
        var categoryTotals: [CategoryGroupKey: Double] = [:]
        for snap in selectedBucket where snap.type == .expense {
            if !snap.splitCategoryAmounts.isEmpty {
                for split in snap.splitCategoryAmounts {
                    let key = CategoryGroupKey(name: split.name, icon: split.icon, colorHex: split.colorHex)
                    categoryTotals[key, default: 0] += split.amount
                }
            } else if let categoryName = snap.categoryName {
                let key = CategoryGroupKey(name: categoryName, icon: snap.categoryIcon ?? "", colorHex: snap.categoryColorHex ?? "")
                categoryTotals[key, default: 0] += snap.amount
            }
        }
        result.expensesByCategory = categoryTotals.map { key, total in
            ExpenseCategoryBucket(name: key.name, icon: key.icon, colorHex: key.colorHex, amount: total)
        }.sorted { $0.amount > $1.amount }
        return result
    }

    /// Calcule les soldes livrets pour plusieurs dates en une passe par compte.
    func livretTotalsAtDates(
        dates: [Date],
        rangeStart: Date,
        savingsAccounts: [Account],
        context: ModelContext
    ) -> [Date: Double] {
        let cal = Calendar.current
        var result: [Date: Double] = [:]
        for d in dates { result[cal.startOfDay(for: d)] = 0 }
        guard !dates.isEmpty else { return result }

        // P4: fetch batch pour les comptes épargne liés (évite N fetches par compte).
        let linkedSavingsAccountIds = Set(
            savingsAccounts
                .filter { !(($0.finaryAccountId ?? "").isEmpty && $0.isSavings) }
                .map(\.id)
        )
        var linkedTxByAccountId: [UUID: [Transaction]] = [:]
        if !linkedSavingsAccountIds.isEmpty {
            var batchDescriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { tx in
                tx.date >= rangeStart && !tx.isHidden
            })
            batchDescriptor.fetchLimit = 10_000
            batchDescriptor.sortBy = [SortDescriptor(\.date, order: .forward)]
            let allRangeTxs = (try? context.fetch(batchDescriptor)) ?? []
            for tx in allRangeTxs {
                guard let accountId = tx.account?.id, linkedSavingsAccountIds.contains(accountId) else { continue }
                linkedTxByAccountId[accountId, default: []].append(tx)
            }
        }

        for account in savingsAccounts {
            let accountId = account.id
            let isManualLivret = (account.finaryAccountId ?? "").isEmpty && account.isSavings
            let txs: [Transaction]
            if isManualLivret {
                // Livret manuel : inclut les tx « exclues des totaux » si elles touchent le livret.
                var allDesc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { tx in tx.date >= rangeStart })
                allDesc.fetchLimit = 3000
                allDesc.sortBy = [SortDescriptor(\.date, order: .forward)]
                let allTxs = (try? context.fetch(allDesc)) ?? []
                var merged: [Transaction] = []
                var seenIds = Set<UUID>()
                for tx in allTxs {
                    guard !seenIds.contains(tx.id) else { continue }
                    if tx.creditedToManualAccountId == accountId || tx.debitedFromManualAccountId == accountId {
                        merged.append(tx); seenIds.insert(tx.id); continue
                    }
                    let text = "\(tx.merchant) \(tx.note)"
                    if Transaction.isTransferToLivret(text: text) || Transaction.isTransferFromLivret(text: text) {
                        merged.append(tx); seenIds.insert(tx.id)
                    }
                }
                txs = merged
            } else {
                txs = linkedTxByAccountId[accountId] ?? []
            }
            if isManualLivret, !txs.isEmpty {
                func signedForLivret(_ tx: Transaction) -> Double {
                    if tx.creditedToManualAccountId == accountId { return tx.amount }
                    if tx.debitedFromManualAccountId == accountId || tx.type == .income { return -tx.amount }
                    return tx.amount
                }
                let asOf = account.manualBalanceAsOfDate ?? .distantPast
                for date in dates {
                    let d = cal.startOfDay(for: date)
                    guard let endOfDay = cal.date(byAdding: .day, value: 1, to: d) else { continue }
                    if d >= asOf {
                        let txsAfterAsOf = txs.filter { $0.date > asOf }
                        let sumUpToEndOfDay = txsAfterAsOf.filter { $0.date < endOfDay }.reduce(0) { $0 + signedForLivret($1) }
                        result[d, default: 0] += account.balance + sumUpToEndOfDay
                    } else {
                        let txsBeforeAsOf = txs.filter { $0.date <= asOf }
                        let sumFromEndToAsOf = txsBeforeAsOf.filter { $0.date >= endOfDay }.reduce(0) { $0 + signedForLivret($1) }
                        result[d, default: 0] += account.balance - sumFromEndToAsOf
                    }
                }
            } else {
                for date in dates {
                    let d = cal.startOfDay(for: date)
                    guard let endOfDay = cal.date(byAdding: .day, value: 1, to: d) else { continue }
                    if txs.isEmpty {
                        result[d, default: 0] += account.balance
                    } else {
                        var prefixSum: [Double] = [0]
                        for tx in txs {
                            let signed = tx.type == .income ? tx.amount : -tx.amount
                            prefixSum.append((prefixSum.last ?? 0) + signed)
                        }
                        var txIndex = 0
                        while txIndex < txs.count && txs[txIndex].date < endOfDay { txIndex += 1 }
                        let runningNetBeforeEndOfDay = prefixSum[txIndex]
                        let totalNet = prefixSum.last ?? 0
                        result[d, default: 0] += account.balance - (totalNet - runningNetBeforeEndOfDay)
                    }
                }
            }
        }
        return result
    }

    /// Solde total des livrets à une date donnée (délègue à livretTotalsAtDates).
    func livretTotal(
        at date: Date,
        rangeStart: Date,
        savingsAccounts: [Account],
        context: ModelContext
    ) -> Double {
        let cal = Calendar.current
        let d = cal.startOfDay(for: date)
        let result = livretTotalsAtDates(dates: [date], rangeStart: rangeStart, savingsAccounts: savingsAccounts, context: context)
        return result[d] ?? 0
    }

    /// Construit le cache livret par période (dernière date de chaque range).
    func buildLivretCache(
        periodRanges: [(start: Date, end: Date)],
        savingsAccounts: [Account],
        context: ModelContext
    ) -> [Date: Double] {
        guard !savingsAccounts.isEmpty else { return [:] }
        let cal = Calendar.current
        guard let globalStart = periodRanges.first?.start else { return [:] }
        var lastDays: [Date] = []
        var periodStartKeys: [Date] = []
        for range in periodRanges {
            guard let lastDay = cal.date(byAdding: .day, value: -1, to: range.end) else { continue }
            lastDays.append(cal.startOfDay(for: lastDay))
            periodStartKeys.append(cal.startOfDay(for: range.start))
        }
        guard lastDays.count == periodStartKeys.count else { return [:] }
        let byDate = livretTotalsAtDates(dates: lastDays, rangeStart: globalStart, savingsAccounts: savingsAccounts, context: context)
        var cache: [Date: Double] = [:]
        for (startKey, lastDay) in zip(periodStartKeys, lastDays) {
            if let value = byDate[lastDay] {
                cache[startKey] = value
            }
        }
        return cache
    }

    // MARK: - Helpers

    private static let shortMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "MMM yyyy"
        return formatter
    }()

    static func shortMonthLabel(_ date: Date) -> String {
        shortMonthFormatter.string(from: date).capitalized
    }
}

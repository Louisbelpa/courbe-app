import Foundation
import SwiftData
import SwiftUI

@Observable
@MainActor
final class TransactionListViewModel {
    struct ExpenseCategoryAggregate {
        let category: Category
        var amount: Double
        var transactionCount: Int
    }

    struct ExplicitPeriod: Equatable {
        var start: Date
        var end: Date
    }

    // MARK: - Synced from @AppStorage

    var salaryDay: Int = 1

    // MARK: - Period / search state

    var selectedPeriodOffset: Int = 0
    var explicitPeriod: ExplicitPeriod? = nil
    var searchText: String = ""

    // MARK: - Cached data

    var cachedSalaryDates: [Date] = []
    var periodTransactions: [Transaction] = []
    var availableMonthKeys: Set<String> = []

    // MARK: - Derived caches

    var cachedPeriodExpenses: [Transaction] = []
    var cachedPeriodIncomes: [Transaction] = []
    var cachedTotalExpenses: Double = 0
    var cachedTotalIncomes: Double = 0
    var cachedExpensesByCategory: [ExpenseCategoryAggregate] = []
    var cachedIncomesBySource: [(source: IncomeSource, amount: Double, count: Int)] = []
    var expensesByCategoryId: [UUID: [Transaction]] = [:]
    var incomesBySourceKey: [String: [Transaction]] = [:]
    var recurringSeriesIds: Set<UUID> = []
    var recurringChargeKeys: Set<String> = []
    /// Masquées sur la période (visibles dans l’UI, exclues des totaux / donut).
    var cachedHiddenInPeriod: [Transaction] = []

    // MARK: - Formatters

    static let monthYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "MMMM yyyy"
        return f
    }()

    static let monthYearSortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    // MARK: - Computed properties

    var startOfTomorrow: Date {
        Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    var useSalaryDates: Bool {
        !cachedSalaryDates.isEmpty
    }

    var selectedPeriodStart: Date {
        if let range = explicitPeriod { return range.start }
        let now = Date()
        if useSalaryDates {
            // Pas de « mois futur » artificiels (+1 mois civil) : uniquement des périodes salaire→salaire
            // (aligné profil source si ancré). Les offsets négatifs venaient simuler mars sans salaire de mars.
            let off = max(0, selectedPeriodOffset)
            guard !cachedSalaryDates.isEmpty else {
                return now.startOfSalaryPeriod(salaryDay: salaryDay)
            }
            let idx = min(off, cachedSalaryDates.count - 1)
            return cachedSalaryDates[idx]
        }
        var start = now.startOfSalaryPeriod(salaryDay: salaryDay)
        if selectedPeriodOffset < 0 {
            for _ in 0..<(-selectedPeriodOffset) {
                start = Calendar.current.date(byAdding: .month, value: 1, to: start) ?? start
            }
        } else {
            for _ in 0..<selectedPeriodOffset {
                start = Calendar.current.date(byAdding: .month, value: -1, to: start) ?? start
            }
        }
        return start
    }

    var selectedPeriodEnd: Date {
        if let range = explicitPeriod { return range.end }
        if useSalaryDates {
            let off = max(0, selectedPeriodOffset)
            guard !cachedSalaryDates.isEmpty else {
                return selectedPeriodStart.endOfSalaryPeriod(salaryDay: salaryDay)
            }
            let idx = min(off, cachedSalaryDates.count - 1)
            if idx == 0 {
                return Date.distantFuture
            }
            return cachedSalaryDates[idx - 1]
        }
        return selectedPeriodStart.endOfSalaryPeriod(salaryDay: salaryDay)
    }

    var searchActive: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var periodExpenses: [Transaction] { cachedPeriodExpenses }
    var periodIncomes: [Transaction] { cachedPeriodIncomes }
    var totalExpenses: Double { cachedTotalExpenses }
    var totalIncomes: Double { cachedTotalIncomes }
    var expensesByCategory: [ExpenseCategoryAggregate] { cachedExpensesByCategory }
    var incomesBySource: [(source: IncomeSource, amount: Double, count: Int)] { cachedIncomesBySource }

    var isAtCurrentPeriod: Bool {
        explicitPeriod == nil && selectedPeriodOffset == 0
    }

    var periodLabel: String {
        if useSalaryDates {
            let living = Date.livingMonthLabel(periodStart: selectedPeriodStart, periodEndExclusive: selectedPeriodEnd)
            let salaryStr = Date.salaryDateShortLabel(selectedPeriodStart)
            return "\(living) (salaire du \(salaryStr))"
        }
        return selectedPeriodStart.salaryPeriodLabel(salaryDay: salaryDay)
    }

    var monthYearLabel: String {
        if useSalaryDates {
            return Date.livingMonthLabel(
                periodStart: selectedPeriodStart,
                periodEndExclusive: selectedPeriodEnd
            )
        }
        return Self.monthYearFormatter.string(from: selectedPeriodStart).capitalized
    }

    func isEmptyState(for tab: TransactionListTab) -> Bool {
        if tab == .expenses {
            return totalExpenses == 0 && periodExpenses.isEmpty
        }
        return totalIncomes == 0 && periodIncomes.isEmpty
    }

    // MARK: - Data methods

    func recurringSeriesKey(for tx: Transaction) -> String {
        let raw = "\(tx.merchant) \(tx.listDisplayTitle)"
        let lowered = raw.lowercased()
        let normalized = lowered.folding(options: .diacriticInsensitive, locale: .current)
        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func recomputeRecurringSeriesIds() {
        let all = periodExpenses + periodIncomes
        let grouped = Dictionary(grouping: all) { recurringSeriesKey(for: $0) }
        var ids = Set<UUID>()
        for (_, txs) in grouped {
            if txs.contains(where: { $0.isRecurrent }) {
                for t in txs {
                    ids.insert(t.id)
                }
            }
        }
        for t in all {
            if recurringChargeKeys.contains(Transaction.recurringDisplayKey(for: t)) {
                ids.insert(t.id)
            }
        }
        recurringSeriesIds = ids
    }

    func updateTransactionListCache(categories: [Category]) {
        let passed = periodTransactions.filter { $0.date < startOfTomorrow && !$0.isPendingBankBooking }
        var expenses = passed.filter { $0.type == .expense }
        var incomes = passed.filter { $0.type == .income }
        if searchActive {
            let q = searchText.lowercased()
            expenses = expenses.filter { $0.displayTitle.lowercased().contains(q) || $0.note.lowercased().contains(q) }
            incomes = incomes.filter { $0.displayTitle.lowercased().contains(q) || $0.note.lowercased().contains(q) }
        }
        cachedPeriodExpenses = expenses
        cachedPeriodIncomes = incomes
        cachedHiddenInPeriod = passed.filter(\.isHidden).sorted { $0.date > $1.date }
        cachedTotalExpenses = expenses.filter { !$0.isHidden }.reduce(0) { $0 + $1.amount }
        cachedTotalIncomes = incomes.filter { $0.countsAsIncomeInTotals }.reduce(0) { $0 + $1.amount }
        let autres = categories.first { $0.name == "Autres" }
        let visibleExp = expenses.filter { !$0.isHidden }
        var splitTotalsByCategoryId: [UUID: (category: Category, amount: Double, txIds: Set<UUID>)] = [:]
        for tx in visibleExp {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    guard let cat = split.category else { continue }
                    var entry = splitTotalsByCategoryId[cat.id] ?? (cat, 0, Set<UUID>())
                    entry.amount += split.amount
                    entry.txIds.insert(tx.id)
                    splitTotalsByCategoryId[cat.id] = entry
                }
            } else if let cat = tx.category ?? autres {
                var entry = splitTotalsByCategoryId[cat.id] ?? (cat, 0, Set<UUID>())
                entry.amount += tx.amount
                entry.txIds.insert(tx.id)
                splitTotalsByCategoryId[cat.id] = entry
            }
        }
        cachedExpensesByCategory = splitTotalsByCategoryId.values.map { entry in
            ExpenseCategoryAggregate(
                category: entry.category,
                amount: entry.amount,
                transactionCount: entry.txIds.count
            )
        }.sorted { $0.amount > $1.amount }
        var byCategory: [UUID: [Transaction]] = [:]
        for tx in expenses {
            if !tx.splitItems.isEmpty {
                let uniqueCatIds = Set(tx.splitItems.compactMap { $0.category?.id })
                for catId in uniqueCatIds {
                    byCategory[catId, default: []].append(tx)
                }
            } else {
                let catId = (tx.category ?? autres)?.id ?? UUID()
                byCategory[catId, default: []].append(tx)
            }
        }
        expensesByCategoryId = byCategory

        let visibleInc = incomes.filter { $0.countsAsIncomeInTotals }
        let groupedInc = Dictionary(grouping: visibleInc) { $0.incomeSource ?? .other }
        cachedIncomesBySource = groupedInc.map { source, txs in
            (source: source, amount: txs.reduce(0) { $0 + $1.amount }, count: txs.count)
        }.sorted { $0.amount > $1.amount }
        var bySource: [String: [Transaction]] = [:]
        for tx in incomes {
            let key = (tx.incomeSource ?? .other).rawValue
            bySource[key, default: []].append(tx)
        }
        incomesBySourceKey = bySource

        recomputeRecurringSeriesIds()
    }

    /// Empreinte du dernier chargement complet ; `nil` = à refaire.
    @ObservationIgnored private var loadedSignature: Int?

    /// Vrai si une opération affichée vient d'être supprimée : la liste doit alors être rechargée sans attendre.
    var holdsDeletedTransactions: Bool {
        periodTransactions.contains { $0.isDeleted || $0.modelContext == nil }
    }

    private func dataSignature(transactionContext: ModelContext, salaryDetectionContext: ModelContext, categories: [Category], defaultsProfileId: UUID) -> Int? {
        guard !transactionContext.hasChanges, !salaryDetectionContext.hasChanges else { return nil }
        var hasher = Hasher()
        for container in [transactionContext.container, salaryDetectionContext.container] {
            hasher.combine(ObjectIdentifier(container))
            hasher.combine(StoreChangeTracker.generation(of: container))
        }
        hasher.combine(defaultsProfileId)
        hasher.combine(SalaryDetection.customKeywords(for: defaultsProfileId))
        hasher.combine(salaryDay)
        hasher.combine(startOfTomorrow)
        hasher.combine(selectedPeriodStart)
        hasher.combine(selectedPeriodEnd)
        hasher.combine(searchText)
        hasher.combine(categories.count)
        return hasher.finalize()
    }

    /// Dates de salaire : profil source si ancré (ex. Perso). Transactions / récurrences : profil actif.
    /// Sans effet si rien n'a changé depuis le dernier chargement (retour sur l'onglet, fiche fermée sans modification).
    func refreshCaches(transactionContext: ModelContext, salaryDetectionContext: ModelContext, categories: [Category], defaultsProfileId: UUID, force: Bool = false) {
        func currentSignature() -> Int? {
            dataSignature(
                transactionContext: transactionContext,
                salaryDetectionContext: salaryDetectionContext,
                categories: categories,
                defaultsProfileId: defaultsProfileId
            )
        }
        if !force, let loadedSignature, loadedSignature == currentSignature() { return }
        defer { loadedSignature = currentSignature() }

        cachedSalaryDates = SalaryDetection.monthPeriodStartDates(
            from: salaryDetectionContext,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsProfileId
        )
        if !cachedSalaryDates.isEmpty && selectedPeriodOffset < 0 {
            selectedPeriodOffset = 0
        }

        var descriptor = FetchDescriptor<Transaction>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 3000
        let fetched = (try? transactionContext.fetch(descriptor)) ?? []
        let all = fetched

        let start = selectedPeriodStart
        let end = selectedPeriodEnd
        // Analyse = opérations comptabilisées uniquement (pas PDNG / OTHR « à venir »).
        periodTransactions = all.filter { $0.date >= start && $0.date < end && !$0.isPendingBankBooking }
        var recurringDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in t.isRecurrent },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        recurringDescriptor.fetchLimit = 5_000
        let recurring = ((try? transactionContext.fetch(recurringDescriptor)) ?? [])
            .filter { $0.type == .expense }
        recurringChargeKeys = Set(recurring.map { Transaction.recurringDisplayKey(for: $0) })
        updateTransactionListCache(categories: categories)

        // Une date par mois suffit : mettre en forme les 3000 dates ralentissait chaque rechargement.
        let calendar = Calendar.current
        var sampleDateByMonth: [DateComponents: Date] = [:]
        for tx in all { sampleDateByMonth[calendar.dateComponents([.year, .month], from: tx.date)] = tx.date }
        availableMonthKeys = Set(sampleDateByMonth.values.map { Self.monthYearSortFormatter.string(from: $0) })
    }

    /// Recharge uniquement les transactions de la période (après changement de période).
    func loadPeriodTransactions(context: ModelContext, categories: [Category]) {
        let start = selectedPeriodStart
        let end = selectedPeriodEnd
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1500
        let fetched = (try? context.fetch(descriptor)) ?? []
        periodTransactions = fetched.filter { !$0.isPendingBankBooking }
        updateTransactionListCache(categories: categories)
    }

    func resetAllCaches() {
        loadedSignature = nil
        periodTransactions = []
        cachedSalaryDates = []
        cachedPeriodExpenses = []
        cachedPeriodIncomes = []
        cachedTotalExpenses = 0
        cachedTotalIncomes = 0
        cachedExpensesByCategory = []
        cachedIncomesBySource = []
        expensesByCategoryId = [:]
        incomesBySourceKey = [:]
        recurringSeriesIds = []
        recurringChargeKeys = []
        cachedHiddenInPeriod = []
    }
}

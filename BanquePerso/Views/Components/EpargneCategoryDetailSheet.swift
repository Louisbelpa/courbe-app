import SwiftUI
import SwiftData

/// Sheet détail catégorie Épargne (depuis l'objectif d'épargne à l'accueil)
struct EpargneCategoryDetailSheet: View {
    let externalPeriodStart: Date?
    let externalPeriodEnd: Date?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var transactions: [Transaction] = []
    @State private var dataLoaded: Bool = false
    @Environment(ProfileManager.self) private var profileManager
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }
    private var epargneCategory: Category? {
        categories.first { ($0.name).localizedCaseInsensitiveContains("pargne") }
    }
    private var peaCategory: Category? {
        categories.first { ($0.name).localizedCaseInsensitiveContains("PEA") }
    }
    private var livretCategory: Category? {
        categories.first { ($0.name).localizedCaseInsensitiveContains("Livret") }
    }

    private var periodStart: Date {
        if let ext = externalPeriodStart { return ext }
        let salaryContext = profileManager.modelContextForSalaryPeriodDetection
        let cachedDates = SalaryDetection.monthPeriodStartDates(
            from: salaryContext,
            salaryDay: salaryDay,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        return cachedDates.first ?? Date().startOfSalaryPeriod(salaryDay: salaryDay)
    }

    private var periodEnd: Date {
        if let ext = externalPeriodEnd { return ext }
        return Calendar.current.date(byAdding: .month, value: 1, to: periodStart) ?? Date()
    }

    var body: some View {
        NavigationStack {
            Group {
                if !dataLoaded {
                    ProgressView("Chargement…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let category = epargneCategory {
                    CategoryPeriodDetailView(
                        periodStart: periodStart,
                        periodEnd: periodEnd,
                        category: category,
                        transactions: transactions,
                        showAmountAsPositive: true,
                        titleOverride: (peaCategory != nil || livretCategory != nil) ? "Épargne & Placements" : nil
                    )
                } else {
                    ContentUnavailableView(
                        "Catégorie introuvable",
                        systemImage: "banknote",
                        description: Text("La catégorie Épargne n'existe pas encore.")
                    )
                }
            }
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .onAppear {
            reloadIfReady()
        }
        .onChange(of: categories) { _, _ in
            reloadIfReady()
        }
    }

    private func reloadIfReady() {
        guard epargneCategory != nil else { return }
        EnableBankingService.syncManualLivretCredits(modelContext: modelContext)
        modelContext.processPendingChanges()
        loadTransactions()
        dataLoaded = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            modelContext.processPendingChanges()
            loadTransactions()
        }
    }

    private func loadTransactions() {
        let start = periodStart
        let end = periodEnd
        let startOfTomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
                    && (t.bankTransactionStatus ?? "") != "OTHR"
                    && (t.bankTransactionStatus ?? "") != "PDNG"
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 500
        let all = (try? modelContext.fetch(descriptor)) ?? []
        let expenseEpargne = all.filter {
            $0.type == .expense
            && (($0.category?.name ?? "").localizedCaseInsensitiveContains("pargne") 
                || ($0.category?.name ?? "").localizedCaseInsensitiveContains("PEA")
                || ($0.category?.name ?? "").localizedCaseInsensitiveContains("Livret"))
            && $0.date < startOfTomorrow
        }
        var descriptorIncome = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
            }
        )
        descriptorIncome.fetchLimit = 500
        let incomeInPeriod = (try? modelContext.fetch(descriptorIncome)) ?? []
            .filter { $0.type == .income && $0.date < startOfTomorrow }
        let retraits = incomeInPeriod.filter { tx in
            if tx.debitedFromManualAccountId != nil { return true }
            let text = "\(tx.merchant) \(tx.note)".lowercased().folding(options: .diacriticInsensitive, locale: .current)
            return SavingsOwnerStore.isOwnerIncomingTransfer(text: text)
        }
        transactions = (expenseEpargne + retraits).sorted { $0.date > $1.date }
    }
}

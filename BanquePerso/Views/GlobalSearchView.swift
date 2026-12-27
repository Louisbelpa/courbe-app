import SwiftUI
import SwiftData
import Combine

struct GlobalSearchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(ProfileManager.self) private var profileManager

    var isEmbeddedInTab: Bool = false

    @State private var searchText = ""
    @State private var transactionToEdit: Transaction? = nil

    @State private var cachedTransactions: [Transaction] = []
    @State private var cachedApproxTransactions: [Transaction] = []
    @State private var cachedAccounts: [Account] = []
    @State private var cachedCategories: [Category] = []
    @State private var cachedFinaryAccounts: [FinaryAccount] = []
    @State private var isSearching = false

    @State private var searchSubject = PassthroughSubject<String, Never>()
    @State private var cancellable: AnyCancellable?

    // Filtres rapides
    enum QuickFilter: String, CaseIterable {
        case all = "Tout"
        case expenses = "Dépenses"
        case income = "Revenus"
        case thisMonth = "Ce mois"
    }
    @State private var activeFilter: QuickFilter = .all

    // Historique de recherche
    private static let recentSearchesKey = "globalSearch_recentSearches"
    @State private var recentSearches: [String] = []

    private let quickCategories: [(name: String, icon: String)] = [
        ("Alimentation", "cart.fill"),
        ("Voyages", "airplane"),
        ("Logement", "house.fill"),
        ("Loisirs", "gamecontroller.fill"),
        ("Épargne", "banknote.fill"),
        ("Transport", "car.fill"),
    ]


    private var hasResults: Bool {
        !cachedTransactions.isEmpty || !cachedAccounts.isEmpty
        || !cachedCategories.isEmpty || !cachedFinaryAccounts.isEmpty
        || !cachedApproxTransactions.isEmpty
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredTransactions: [Transaction] {
        switch activeFilter {
        case .all:
            return cachedTransactions
        case .expenses:
            return cachedTransactions.filter { $0.type == .expense }
        case .income:
            return cachedTransactions.filter { $0.type == .income }
        case .thisMonth:
            let cal = Calendar.current
            let now = Date()
            return cachedTransactions.filter { cal.isDate($0.date, equalTo: now, toGranularity: .month) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    filterChips
                        .padding(.top, 8)

                    if trimmedSearch.count < 2 && !isSearching {
                        emptyState
                    } else if isSearching {
                        loadingState
                    } else if trimmedSearch.count >= 2 && !hasResults {
                        noResultsState
                    } else {
                        resultsView
                    }
                }
            }
            .scrollIndicators(.hidden)
            .background(AppDesign.background)
            // En onglet « Recherche » système, le conteneur haut est étroit (~44 pt) : le tiroir
            // navigationBarDrawer entre en conflit avec la barre UIKit (~54 pt + safe area).
            .modifier(SystemSearchField(text: $searchText, isEmbeddedInTab: isEmbeddedInTab))
            .navigationTitle("Recherche")
            .appPageHeader(search: $searchText)
            .toolbar {
                if !isEmbeddedInTab {
                    AppToolbarItem(placement: .topBarTrailing) {
                        Button("Fermer") { dismiss() }
                            .foregroundStyle(CurveDesign.barAccent)
                    }
                }
            }
            .sheet(item: $transactionToEdit) { transaction in
                AddTransactionView(transaction: transaction)
            }
            .onAppear {
                // Revenir dans cette vue peut garder du state. On nettoie pour éviter
                // des résultats “fantômes” d'un ancien profil.
                cancellable?.cancel()
                cancellable = nil

                cachedTransactions = []
                cachedApproxTransactions = []
                cachedAccounts = []
                cachedCategories = []
                cachedFinaryAccounts = []
                isSearching = false
                activeFilter = .all

                setupDebounce()
                loadRecentSearches()
            }
            .onChange(of: profileManager.activeProfile.id) { _, _ in
                // Le `sink` Combine capturant le `modelContext` au moment de la souscription,
                // on recrée le debounce à chaque switch de profil.
                cancellable?.cancel()
                cancellable = nil

                cachedTransactions = []
                cachedApproxTransactions = []
                cachedAccounts = []
                cachedCategories = []
                cachedFinaryAccounts = []
                isSearching = false
                activeFilter = .all

                setupDebounce()

                let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                if q.count >= 2 {
                    searchSubject.send(q)
                }
            }
            .onChange(of: searchText) { _, newValue in
                searchSubject.send(newValue)
            }
        }
    }

    // MARK: - Filter Chips

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickFilter.allCases, id: \.self) { filter in
                    Button {
                        withAnimation(AppMotion.listSegment) {
                            activeFilter = filter
                        }
                    } label: {
                        Text(filter.rawValue)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(activeFilter == filter ? .white : AppDesign.titleColor)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(activeFilter == filter ? AppDesign.accentFill : AppDesign.cardBackground)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !recentSearches.isEmpty {
                recentSearchesSection
            }
            quickCategoriesSection
        }
        .padding(.top, 20)
    }

    private var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recherches récentes")
                    .font(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.captionColor)
                    .textCase(.uppercase)
                Spacer()
                Button("Effacer") {
                    recentSearches = []
                    UserDefaults.standard.removeObject(forKey: Self.recentSearchesKey)
                }
                .font(.caption)
                .foregroundStyle(AppDesign.accent)
            }
            .padding(.horizontal, AppDesign.horizontalPadding)

            VStack(spacing: 0) {
                ForEach(recentSearches, id: \.self) { term in
                    Button {
                        searchText = term
                        searchSubject.send(term)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                            Text(term)
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.titleColor)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        .padding(.horizontal, AppDesign.horizontalPadding)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)

                    if term != recentSearches.last {
                        Divider()
                            .padding(.leading, AppDesign.horizontalPadding + 26)
                    }
                }
            }
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .padding(.horizontal, AppDesign.horizontalPadding)
        }
    }

    private var quickCategoriesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Catégories rapides")
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.captionColor)
                .textCase(.uppercase)
                .padding(.horizontal, AppDesign.horizontalPadding)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                ForEach(quickCategories, id: \.name) { cat in
                    Button {
                        searchText = cat.name
                        searchSubject.send(cat.name)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: cat.icon)
                                .font(.caption)
                                .foregroundStyle(AppDesign.accent)
                            Text(cat.name)
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.titleColor)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(AppDesign.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
        }
    }


    // MARK: - Loading / No Results

    private var loadingState: some View {
        HStack {
            Spacer()
            ProgressView()
            Spacer()
        }
        .padding(.vertical, 48)
    }

    private var noResultsState: some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: AppTypography.emptyStateIconSize))
                .foregroundStyle(AppDesign.captionColor)
            Text("Aucun résultat")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
            Text("Essaie avec un autre montant ou libellé")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    // MARK: - Results

    private var resultsView: some View {
        VStack(spacing: 16) {
            if !cachedAccounts.isEmpty {
                resultSection(title: "Comptes bancaires") {
                    ForEach(cachedAccounts) { account in
                        NavigationLink {
                            AccountTransactionsView(account: account)
                        } label: {
                            accountRow(account)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !cachedFinaryAccounts.isEmpty {
                resultSection(title: "Comptes Finary") {
                    ForEach(cachedFinaryAccounts) { account in
                        finaryRow(account)
                    }
                }
            }

            if !cachedCategories.isEmpty {
                resultSection(title: "Catégories") {
                    ForEach(cachedCategories) { category in
                        categoryRow(category)
                    }
                }
            }

            if !filteredTransactions.isEmpty {
                resultSection(title: "Transactions (\(filteredTransactions.count))") {
                    ForEach(filteredTransactions) { transaction in
                        Button {
                            transactionToEdit = transaction
                        } label: {
                            transactionRow(transaction)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filteredTransactions.isEmpty && !cachedApproxTransactions.isEmpty {
                resultSection(title: "Résultats approximatifs") {
                    ForEach(cachedApproxTransactions) { transaction in
                        Button {
                            transactionToEdit = transaction
                        } label: {
                            transactionRow(transaction)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 12)
    }

    private func resultSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.captionColor)
                .textCase(.uppercase)
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.bottom, 8)

            VStack(spacing: 0) {
                content()
            }
            .padding(.vertical, 4)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .padding(.horizontal, AppDesign.horizontalPadding)
        }
    }

    // MARK: - Suggestions Logic


    private func loadTransactionsForPeriod(from start: Date, to end: Date) {
        let txs = QueryOptimization.fetchTransactions(
            context: modelContext, from: start, to: end, limit: 200
        )
        cachedTransactions = Array(txs.prefix(100))
        cachedAccounts = []
        cachedCategories = []
        cachedFinaryAccounts = []
        activeFilter = .all
    }

    // MARK: - Debounce + Search

    private func setupDebounce() {
        // Évite les doubles subscriptions si la vue est ré-ouverte.
        cancellable?.cancel()
        cancellable = nil

        cancellable = searchSubject
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { value in
                performSearch(value)
            }
    }

    private func performSearch(_ raw: String) {
        let originalQuery = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = normalizedSearchToken(originalQuery)

        guard query.count >= 2 else {
            cachedTransactions = []
            cachedApproxTransactions = []
            cachedAccounts = []
            cachedCategories = []
            cachedFinaryAccounts = []
            isSearching = false
            return
        }

        isSearching = true
        saveRecentSearch(originalQuery)

        let allAccounts = QueryOptimization.fetchCurrentAccounts(context: modelContext)
            + QueryOptimization.fetchSavingsAccounts(context: modelContext)
        cachedAccounts = allAccounts.filter { account in
            normalizedSearchToken(account.name).contains(query)
        }

        if let cat = QueryOptimization.fetchCategory(named: originalQuery, context: modelContext) {
            cachedCategories = [cat]
        } else {
            let allCategories = (try? modelContext.fetch(FetchDescriptor<Category>())) ?? []
            cachedCategories = allCategories.filter { category in
                normalizedSearchToken(category.name).contains(query)
            }
        }

        let allFinary = (try? modelContext.fetch(FetchDescriptor<FinaryAccount>())) ?? []
        cachedFinaryAccounts = allFinary.filter { account in
            normalizedSearchToken(account.name).contains(query)
            || normalizedSearchToken(account.bankName ?? "").contains(query)
        }

        let sixMonthsAgo = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()
        let recentTxs = QueryOptimization.fetchTransactions(
            context: modelContext, from: sixMonthsAgo, to: Date(), limit: 1000
        )
        let baseMatches = recentTxs.filter { tx in
            normalizedSearchToken(tx.merchant).contains(query)
            || normalizedSearchToken(tx.note).contains(query)
            || normalizedSearchToken(tx.displayTitle).contains(query)
            || normalizedSearchToken(tx.category?.name ?? "").contains(query)
            || normalizedSearchToken(tx.account?.name ?? "").contains(query)
            || fuzzyMatches(query: query, candidate: tx.merchant)
            || fuzzyMatches(query: query, candidate: tx.note)
            || fuzzyMatches(query: query, candidate: tx.displayTitle)
            || fuzzyMatches(query: query, candidate: tx.category?.name ?? "")
            || fuzzyMatches(query: query, candidate: tx.account?.name ?? "")
        }
        cachedTransactions = Array(baseMatches.prefix(50))

        // Fallback fuzzy léger uniquement quand aucune transaction exacte n'est trouvée.
        if cachedTransactions.isEmpty {
            let fuzzyPool = Array(recentTxs.prefix(500))
            let approx = fuzzyPool.filter { tx in
                let fields = [
                    tx.merchant,
                    tx.note,
                    tx.displayTitle,
                    tx.category?.name ?? "",
                    tx.account?.name ?? ""
                ].map(normalizedSearchToken)
                return fields.contains { levenshteinDistance(query, $0) <= 2 }
            }
            cachedApproxTransactions = Array(approx.prefix(20))
        } else {
            cachedApproxTransactions = []
        }

        isSearching = false
    }

    private func normalizedSearchToken(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func levenshteinDistance(_ a: String, _ b: String) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }

        var previous = Array(0...rhs.count)
        for (i, lc) in lhs.enumerated() {
            var current = [i + 1]
            current.reserveCapacity(rhs.count + 1)
            for (j, rc) in rhs.enumerated() {
                let insertCost = current[j] + 1
                let deleteCost = previous[j + 1] + 1
                let replaceCost = previous[j] + (lc == rc ? 0 : 1)
                current.append(min(insertCost, deleteCost, replaceCost))
            }
            previous = current
        }
        return previous[rhs.count]
    }

    private func fuzzyMatches(query: String, candidate: String) -> Bool {
        let normalizedCandidate = normalizedSearchToken(candidate)
        guard !normalizedCandidate.isEmpty else { return false }
        let tokens = normalizedCandidate.split(separator: " ").map(String.init)
        let threshold: Int = query.count <= 5 ? 1 : 2
        for token in tokens where token.count >= 3 {
            if token.contains(query) || query.contains(token) { return true }
            if levenshteinDistance(query, token) <= threshold { return true }
        }
        return levenshteinDistance(query, normalizedCandidate) <= 2
    }

    // MARK: - Recent Searches

    private func loadRecentSearches() {
        recentSearches = UserDefaults.standard.stringArray(forKey: Self.recentSearchesKey) ?? []
    }

    private func saveRecentSearch(_ term: String) {
        guard !term.isEmpty else { return }
        var list = UserDefaults.standard.stringArray(forKey: Self.recentSearchesKey) ?? []
        list.removeAll { $0.lowercased() == term.lowercased() }
        list.insert(term, at: 0)
        if list.count > 8 { list = Array(list.prefix(8)) }
        UserDefaults.standard.set(list, forKey: Self.recentSearchesKey)
        recentSearches = list
    }

    // MARK: - Row Views

    private func accountRow(_ account: Account) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(account.color.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: account.iconName)
                    .font(.caption)
                    .foregroundStyle(account.color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text(account.isSavings ? "Épargne" : "Courant")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Spacer()
            Text(account.balance.currencyFormatted)
                .font(.subheadline)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 8)
    }

    private func finaryRow(_ account: FinaryAccount) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(AppDesign.accent.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.caption)
                    .foregroundStyle(AppDesign.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(.subheadline)
                    .fontWeight(.medium)
                if let bank = account.bankName {
                    Text(bank)
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
            Spacer()
            Text(account.balance.currencyFormatted)
                .font(.subheadline)
                .fontWeight(.semibold)
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 8)
    }

    private func categoryRow(_ category: Category) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(category.color.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: category.icon)
                    .font(.caption)
                    .foregroundStyle(category.color)
            }
            Text(category.name)
                .font(.subheadline)
            Spacer()
            if let budget = category.budgetAmount, budget > 0 {
                Text("\(Int(budget)) €/mois")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 8)
    }

    private func transactionRow(_ transaction: Transaction) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((transaction.category?.color ?? AppDesign.captionColor).opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: transaction.category?.icon ?? (transaction.type == .income ? "arrow.down.circle.fill" : "creditcard.fill"))
                    .font(.caption)
                    .foregroundStyle(transaction.category?.color ?? AppDesign.captionColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.displayTitle)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(transaction.date, format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                    if let acc = transaction.account {
                        Text("· \(acc.name)")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
            Text(transaction.type == .expense ? "-\(transaction.amount.currencyFormatted)" : "+\(transaction.amount.currencyFormatted)")
                .font(.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(transaction.type == .expense ? AppDesign.titleColor : AppDesign.income)
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 8)
    }
}

/// Champ de recherche d'iOS. L'affichage en courbe a le sien, dans l'en-tête coloré (`appPageHeader(search:)`).
private struct SystemSearchField: ViewModifier {
    @Binding var text: String
    let isEmbeddedInTab: Bool

    func body(content: Content) -> some View {
        if CurveDesign.isActive {
            content
        } else {
            content.searchable(
                text: $text,
                placement: isEmbeddedInTab ? .toolbar : .navigationBarDrawer(displayMode: .always),
                prompt: "Rechercher…"
            )
        }
    }
}

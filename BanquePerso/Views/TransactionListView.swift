import SwiftUI
import SwiftData
import Charts

/// Onglet de la vue Transactions : Dépenses ou Revenus (pour Picker segmenté).
enum TransactionListTab: String, CaseIterable {
    case expenses = "Dépenses"
    case incomes = "Revenus"
}

struct TransactionListView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(NavigationState.self) private var navigationState
    @Environment(AppEventBus.self) private var appEventBus
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    /// Quand non nil, ouvre directement sur cet onglet (ex. depuis la carte Revenus/Dépenses de l'accueil).
    var initialTab: TransactionListTab? = nil
    /// Quand true, affiche un bouton Fermer (vue poussée depuis l'accueil) pour éviter le geste retour qui peut crasher.
    var showAsPushedView: Bool = false

    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @Environment(ProfileManager.self) private var profileManager
    @Environment(\.scenePhase) private var scenePhase

    private var salaryDay: Int { profileManager.effectiveSalaryDay() }

    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
    }

    @State private var vm = TransactionListViewModel()
    /// Rechargement en attente après une modification.
    @State private var reloadTask: Task<Void, Never>?

    private func reloadAfterEdit() {
        vm.refreshCaches(
            transactionContext: modelContext,
            salaryDetectionContext: profileManager.modelContextForSalaryPeriodDetection,
            categories: categories,
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
    }

    /// Onglet actif : Dépenses ou Revenus (contrôle segmenté natif).
    @State private var selectedTab: TransactionListTab = .expenses
    @State private var transactionToEdit: Transaction? = nil
    @State private var showPeriodPicker = false
    @State private var showFilterSheet = false
    /// Skeleton au premier chargement.
    @State private var analysisContentVisible = false
    /// Données prêtes (cache + transactions chargées) pour déclencher la transition.
    @State private var analysisDataReady = false

    /// Sélection dans les résultats de recherche (Analyse).
    @State private var searchSelectionMode = false
    @State private var searchSelectedIds: Set<UUID> = []
    @State private var showSearchCategoryPicker = false
    @State private var searchRowYBounds: [Int: ClosedRange<CGFloat>] = [:]
    @State private var searchDragStartIndex: Int?
    @State private var searchDragInitialSelection: Set<UUID> = []
    @State private var searchDragStartWasSelected = false

    /// Sélection de catégories de dépenses (Analyse).
    @State private var categorySelectionMode = false
    @State private var selectedCategoryIds: Set<UUID> = []

    private static let analyseSearchTxSpace = "analyseSearchTxList"

    private var currentSearchResults: [Transaction] {
        selectedTab == .expenses ? vm.periodExpenses : vm.periodIncomes
    }

    private var hiddenForCurrentTab: [Transaction] {
        switch selectedTab {
        case .expenses:
            return vm.cachedHiddenInPeriod.filter { $0.type == .expense }
        case .incomes:
            return vm.cachedHiddenInPeriod.filter { $0.type == .income }
        }
    }

    private var searchResultsToolbarVisible: Bool {
        vm.searchActive && !currentSearchResults.isEmpty
    }

    private var categorySelectionToolbarVisible: Bool {
        !vm.searchActive && selectedTab == .expenses && !vm.isEmptyState(for: .expenses)
    }

    private var anySelectionModeActive: Bool {
        searchSelectionMode || categorySelectionMode
    }

    private var selectedExpenseCategories: [TransactionListViewModel.ExpenseCategoryAggregate] {
        vm.expensesByCategory.filter { selectedCategoryIds.contains($0.category.id) }
    }

    private var selectedExpenseCategoriesTotal: Double {
        selectedExpenseCategories.reduce(0) { $0 + $1.amount }
    }

    private var selectedExpenseCategoriesTransactionCount: Int {
        selectedExpenseCategories.reduce(0) { $0 + $1.transactionCount }
    }

    private var epargneCategoryFromList: Category? {
        categories.first {
            let name = $0.name.lowercased()
            return name.contains("pargne") || name.contains("livret") || name.contains("pea")
        }
    }

    @ViewBuilder
    private var analysisScrollContent: some View {
        LazyVStack(spacing: 0) {
            if analysisContentVisible {
                VStack(spacing: 0) {
                    periodAndTabsCard

                    if vm.searchActive {
                        searchResultsSection
                    } else if vm.isEmptyState(for: selectedTab) {
                        emptyState
                    } else {
                        donutSection
                    }
                }
                .simultaneousGestureWhen(!anySelectionModeActive) {
                    DragGesture(minimumDistance: 50)
                        .onEnded { value in
                            let horizontal = value.translation.width
                            let vertical = value.translation.height
                            guard abs(horizontal) > abs(vertical) * 1.5, abs(horizontal) > 60 else { return }
                            withAnimation(AppMotion.listSegment) {
                                if horizontal < 0 { selectedTab = .incomes } else { selectedTab = .expenses }
                            }
                        }
                }
                if !vm.searchActive && !vm.isEmptyState(for: selectedTab) {
                    categoryListSection
                }
            } else {
                analysisSkeleton
            }
        }
    }

    var body: some View {
        @Bindable var bindableVM = vm
        NavigationStack {
            ScrollView {
                analysisScrollContent
            }
            .scrollIndicators(.hidden)
            .refreshable {
                await AppMotion.waitForPullAnimation()
                vm.refreshCaches(
                    transactionContext: modelContext,
                    salaryDetectionContext: profileManager.modelContextForSalaryPeriodDetection,
                    categories: categories,
                    defaultsProfileId: salaryPeriodDefaultsProfileId,
                    force: true
                )
            }
            .contentShape(Rectangle())
            .simultaneousGestureWhen(!anySelectionModeActive) {
                DragGesture(minimumDistance: 40)
                    .onEnded { value in
                        let startX = value.startLocation.x
                        let translation = value.translation.width
                        if startX < 50 && translation > 60 {
                            navigationState.navigateToHome()
                        }
                    }
            }
            .background(AppDesign.background)
            .background(NavigationPopGestureFix(suppressInteractivePop: anySelectionModeActive))
            .navigationTitle(
                categorySelectionMode && !selectedCategoryIds.isEmpty
                    ? "\(selectedCategoryIds.count) catégorie\(selectedCategoryIds.count > 1 ? "s" : "")"
                    : "Analyse"
            )
            .appPageHeader()
            .toolbar {
                if searchResultsToolbarVisible {
                    if searchSelectionMode {
                        AppToolbarItem(placement: .cancellationAction) {
                            Button("Annuler") {
                                searchSelectionMode = false
                                searchSelectedIds = []
                            }
                            .foregroundStyle(CurveDesign.barAccent)
                        }
                        AppToolbarItem(placement: .primaryAction) {
                            Button("Catégoriser") { showSearchCategoryPicker = true }
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(searchSelectedIds.isEmpty ? CurveDesign.barDisabled : CurveDesign.barAccent)
                                .disabled(searchSelectedIds.isEmpty)
                        }
                    } else {
                        AppToolbarItem(placement: .primaryAction) {
                            Button {
                                searchSelectionMode = true
                                searchSelectedIds = []
                            } label: {
                                Image(systemName: "checkmark.circle")
                                    .accessibilityLabel("Sélectionner")
                            }
                        }
                    }
                } else if categorySelectionToolbarVisible {
                    if categorySelectionMode {
                        AppToolbarItem(placement: .cancellationAction) {
                            Button("Annuler") {
                                categorySelectionMode = false
                                selectedCategoryIds = []
                            }
                            .foregroundStyle(CurveDesign.barAccent)
                        }
                        AppToolbarItem(placement: .primaryAction) {
                            Button(selectedCategoryIds.count == vm.expensesByCategory.count ? "Tout désélectionner" : "Tout") {
                                if selectedCategoryIds.count == vm.expensesByCategory.count {
                                    selectedCategoryIds = []
                                } else {
                                    selectedCategoryIds = Set(vm.expensesByCategory.map(\.category.id))
                                }
                            }
                            .font(.subheadline)
                            .foregroundStyle(CurveDesign.barAccent)
                        }
                    } else {
                        AppToolbarItem(placement: .primaryAction) {
                            Button {
                                categorySelectionMode = true
                                selectedCategoryIds = []
                            } label: {
                                Image(systemName: "checkmark.circle")
                                    .accessibilityLabel("Sélectionner des catégories")
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $transactionToEdit) { transaction in
            AddTransactionView(transaction: transaction)
                .presentationBackground(.ultraThinMaterial)
                .onDisappear {
                    vm.refreshCaches(
                        transactionContext: modelContext,
                        salaryDetectionContext: profileManager.modelContextForSalaryPeriodDetection,
                        categories: categories,
                        defaultsProfileId: salaryPeriodDefaultsProfileId
                    )
                }
        }
        .appPageHeader()
        .onAppear {
            vm.salaryDay = salaryDay
            if let tab = initialTab {
                selectedTab = tab
            }
            vm.refreshCaches(
                transactionContext: modelContext,
                salaryDetectionContext: profileManager.modelContextForSalaryPeriodDetection,
                categories: categories,
                defaultsProfileId: salaryPeriodDefaultsProfileId
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                analysisDataReady = true
            }
        }
        .onChange(of: analysisDataReady) {
            if analysisDataReady {
                withAnimation(AppMotion.easeShort) {
                    analysisContentVisible = true
                }
            }
        }
        .onChange(of: salaryDay) { _, newValue in
            vm.salaryDay = newValue
        }
        .onChange(of: profileManager.activeProfile) { _, new in
            vm.salaryDay = salaryDay
            let ctx = profileManager.activeContainer.mainContext
            vm.refreshCaches(
                transactionContext: ctx,
                salaryDetectionContext: profileManager.modelContextForSalaryPeriodDetection,
                categories: categories,
                defaultsProfileId: salaryPeriodDefaultsProfileId
            )
        }
        .onChange(of: vm.selectedPeriodStart) {
            categorySelectionMode = false
            selectedCategoryIds = []
            vm.loadPeriodTransactions(context: modelContext, categories: categories)
        }
        .onChange(of: vm.explicitPeriod?.start) {
            categorySelectionMode = false
            selectedCategoryIds = []
            vm.loadPeriodTransactions(context: modelContext, categories: categories)
        }
        
        .onChange(of: navigationState.pendingAnalyseSubTab) { _, subTab in
            if let subTab {
                switch subTab {
                case .revenus: selectedTab = .incomes
                case .expenses: selectedTab = .expenses
                }
                navigationState.pendingAnalyseSubTab = nil
            }
        }
        .onChange(of: appEventBus.transactionsChangedToken) {
            reloadTask?.cancel()
            if vm.holdsDeletedTransactions {
                reloadAfterEdit()
                return
            }
            // Laisser finir l'animation (fiche qui se ferme, glissement) et regrouper les modifications rapprochées.
            let profileId = profileManager.activeProfile.id
            reloadTask = Task { @MainActor in
                try? await Task.sleep(for: AppMotion.reloadDelay)
                guard !Task.isCancelled, profileManager.activeProfile.id == profileId else { return }
                reloadAfterEdit()
            }
        }
        .onChange(of: appEventBus.didDeleteAllDataToken) {
            vm.resetAllCaches()
            transactionToEdit = nil
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                transactionToEdit = nil
                showPeriodPicker = false
                showFilterSheet = false
                showSearchCategoryPicker = false
                searchSelectionMode = false
                categorySelectionMode = false
                selectedCategoryIds = []
            }
        }
        .onChange(of: vm.searchActive) { _, active in
            if !active {
                searchSelectionMode = false
                searchSelectedIds = []
            } else {
                categorySelectionMode = false
                selectedCategoryIds = []
            }
        }
        .onChange(of: selectedTab) { _, _ in
            if vm.searchActive {
                searchSelectionMode = false
                searchSelectedIds = []
            }
            categorySelectionMode = false
            selectedCategoryIds = []
        }
        .sheet(isPresented: $showSearchCategoryPicker) {
            RecentCategoryPickerSheet(
                selectedIds: searchSelectedIds,
                categories: categories
            ) {
                showSearchCategoryPicker = false
                searchSelectionMode = false
                searchSelectedIds = []
            }
        }
        .sheet(isPresented: $showPeriodPicker) {
            PeriodPickerSheet(
                salaryDay: salaryDay,
                currentStart: vm.selectedPeriodStart,
                currentEnd: vm.selectedPeriodEnd,
                availableMonthKeys: vm.availableMonthKeys,
                onSelectPeriod: { start, end in
                    vm.explicitPeriod = .init(start: start, end: end)
                    showPeriodPicker = false
                    DispatchQueue.main.async {
                        vm.loadPeriodTransactions(context: modelContext, categories: categories)
                    }
                },
                onDismiss: { showPeriodPicker = false }
            )
        }
    }

    /// Skeleton au premier chargement de l'onglet Analyse : mêmes dimensions que la vue réelle (carte période, donut, liste catégories).
    private var analysisSkeleton: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(AppDesign.captionColor.opacity(0.2))
                        .frame(width: 44, height: 44)
                    Spacer()
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(AppDesign.captionColor.opacity(0.25))
                        .frame(width: 140, height: 20)
                    Spacer()
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(AppDesign.captionColor.opacity(0.2))
                        .frame(width: 44, height: 44)
                }
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.vertical, 16)

                HStack(spacing: 8) {
                    Capsule().fill(AppDesign.captionColor.opacity(0.2)).frame(maxWidth: .infinity).frame(height: 32)
                    Capsule().fill(AppDesign.captionColor.opacity(0.15)).frame(maxWidth: .infinity).frame(height: 32)
                }
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.vertical, 8)
            }
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 16)

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(AppDesign.captionColor.opacity(0.12), lineWidth: 24)
                        .frame(width: 200, height: 200)
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.captionColor.opacity(0.2))
                            .frame(width: 80, height: 24)
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.captionColor.opacity(0.15))
                            .frame(width: 120, height: 12)
                    }
                }
                .frame(height: 220)
            }
            .padding(AppDesign.cardPadding)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 16)

            VStack(alignment: .leading, spacing: 0) {
                RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                    .fill(AppDesign.captionColor.opacity(0.2))
                    .frame(width: 160, height: 16)
                    .padding(.bottom, 12)

                ForEach(0..<6, id: \.self) { _ in
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(AppDesign.captionColor.opacity(0.15))
                                .frame(width: 44, height: 44)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(AppDesign.captionColor.opacity(0.2))
                                .frame(width: 100, height: 14)
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(AppDesign.captionColor.opacity(0.15))
                                .frame(width: 70, height: 10)
                        }
                        Spacer()
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(AppDesign.captionColor.opacity(0.2))
                            .frame(width: 56, height: 14)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor.opacity(0.3))
                    }
                    .frame(height: 44)
                }
            }
            .padding(AppDesign.cardPadding)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
    }

    // MARK: - Résultats de recherche
    private var searchResultsSection: some View {
        let results = currentSearchResults
        let flatOrderedIds = results.map(\.id)
        let txIdToFlatIndex = Dictionary(uniqueKeysWithValues: results.enumerated().map { ($0.element.id, $0.offset) })

        return VStack(spacing: 0) {
            if results.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: AppTypography.emptyStateIconSize))
                        .foregroundStyle(AppDesign.captionColor)
                    Text("Aucun résultat")
                        .font(.headline)
                    Text("Essaie avec un autre montant ou libellé")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(results) { tx in
                        Group {
                            if searchSelectionMode {
                                Button {
                                    if searchSelectedIds.contains(tx.id) {
                                        searchSelectedIds.remove(tx.id)
                                    } else {
                                        searchSelectedIds.insert(tx.id)
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: searchSelectedIds.contains(tx.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(searchSelectedIds.contains(tx.id) ? AppDesign.accent : AppDesign.captionColor.opacity(0.6))
                                        TransactionRowView(
                                            transaction: tx,
                                            forceRecurrentDisplay: vm.recurringSeriesIds.contains(tx.id)
                                                || (tx.type == .expense && tx.category?.name == "Abonnements")
                                        )
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(.horizontal, AppDesign.horizontalPadding)
                                    .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                                .transactionRowDragMarker(
                                    selectionMode: searchSelectionMode,
                                    flatIndex: txIdToFlatIndex[tx.id] ?? 0,
                                    coordinateSpace: Self.analyseSearchTxSpace
                                )
                            } else {
                                Button {
                                    transactionToEdit = tx
                                } label: {
                                    TransactionRowView(
                                        transaction: tx,
                                        forceRecurrentDisplay: vm.recurringSeriesIds.contains(tx.id)
                                            || (tx.type == .expense && tx.category?.name == "Abonnements")
                                    )
                                        .padding(.horizontal, AppDesign.horizontalPadding)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider()
                            .padding(.leading, AppDesign.horizontalPadding)
                    }
                }
                .coordinateSpace(name: Self.analyseSearchTxSpace)
                .onPreferenceChange(TransactionRowIndexYBoundsKey.self) { searchRowYBounds = $0 }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard searchSelectionMode else { return }
                            if abs(value.translation.width) > abs(value.translation.height) { return }
                            let y = value.location.y
                            if searchDragStartIndex == nil {
                                guard let idx = TransactionDragSelection.index(atY: y, bounds: searchRowYBounds) else { return }
                                searchDragStartIndex = idx
                                searchDragInitialSelection = searchSelectedIds
                                searchDragStartWasSelected = searchSelectedIds.contains(flatOrderedIds[idx])
                            }
                            guard let a = searchDragStartIndex,
                                  let b = TransactionDragSelection.index(atY: y, bounds: searchRowYBounds) else { return }
                            let lo = min(a, b)
                            let hi = max(a, b)
                            TransactionDragSelection.applyRange(
                                lo: lo,
                                hi: hi,
                                orderedIds: flatOrderedIds,
                                dragInitialSelection: searchDragInitialSelection,
                                startWasSelected: searchDragStartWasSelected,
                                into: &searchSelectedIds
                            )
                        }
                        .onEnded { _ in
                            searchDragStartIndex = nil
                            searchDragInitialSelection = []
                        },
                    // Hors sélection, le geste ne doit pas suivre chaque défilement.
                    including: searchSelectionMode ? .all : .subviews
                )
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.top, 12)

                Text("\(results.count) résultat\(results.count > 1 ? "s" : "")")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(.top, 8)
            }
        }
    }

    /// Barre période + onglets Dépenses/Entrées dans une carte à bords arrondis (cohérent avec le reste de l'écran).
    private var periodAndTabsCard: some View {
        VStack(spacing: 0) {
            monthNavigationBar
            tabsBar
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.top, 16)
    }

    // MARK: - Navigation mois (flèches + libellé + chevron)

    private var monthNavigationBar: some View {
        HStack {
            Button {
                HapticService.lightTap()
                vm.explicitPeriod = nil
                vm.selectedPeriodOffset += 1
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(
                        vm.useSalaryDates && vm.selectedPeriodOffset >= vm.cachedSalaryDates.count - 1
                            ? AppDesign.captionColor.opacity(0.35)
                            : AppDesign.accent
                    )
            }
            .disabled(vm.useSalaryDates && vm.selectedPeriodOffset >= vm.cachedSalaryDates.count - 1)
            Spacer()
            Button {
                HapticService.lightTap()
                showPeriodPicker = true
            } label: {
                HStack(spacing: 4) {
                    Text(vm.monthYearLabel)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
            Spacer()
            Button {
                HapticService.lightTap()
                vm.explicitPeriod = nil
                vm.selectedPeriodOffset -= 1
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(
                        vm.useSalaryDates
                            ? (vm.selectedPeriodOffset <= 0 ? AppDesign.captionColor.opacity(0.35) : AppDesign.accent)
                            : (vm.selectedPeriodOffset <= -12 ? AppDesign.captionColor.opacity(0.35) : AppDesign.accent)
                    )
            }
            .disabled(vm.useSalaryDates ? vm.selectedPeriodOffset <= 0 : vm.selectedPeriodOffset <= -12)
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 16)
    }

    // MARK: - Onglets Dépenses | Entrées (Picker segmenté natif)
    private var tabsBar: some View {
        Picker("Type", selection: $selectedTab.animation(AppMotion.listSegment)) {
            Text("Dépenses").tag(TransactionListTab.expenses)
            Text("Revenus").tag(TransactionListTab.incomes)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.vertical, 8)
    }

    // MARK: - Donut avec total au centre
    private var donutSection: some View {
        let hasCategorySelection = categorySelectionMode && !selectedCategoryIds.isEmpty
        let total = if hasCategorySelection {
            selectedExpenseCategoriesTotal
        } else {
            selectedTab == .expenses ? vm.totalExpenses : vm.totalIncomes
        }
        let data: [(id: String, amount: Double, color: Color)] = if selectedTab == .expenses {
            (hasCategorySelection
                ? vm.expensesByCategory.filter { selectedCategoryIds.contains($0.category.id) }
                : vm.expensesByCategory
            ).map { ($0.category.name, $0.amount, $0.category.color) }
        } else {
            vm.incomesBySource.map { ($0.source.label, $0.amount, AppDesign.income) }
        }
        let centerLabel = if hasCategorySelection {
            "SÉLECTION"
        } else {
            selectedTab == .expenses ? "SORTIES D'ARGENT" : "REVENUS"
        }
        return VStack(spacing: 16) {
            if data.isEmpty {
                Text(selectedTab == .expenses ? "Aucune dépense" : "Aucun revenu")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(height: 200)
            } else {
                Chart(data, id: \.id) { item in
                    SectorMark(
                        angle: .value("Montant", item.amount),
                        innerRadius: .ratio(0.55),
                        angularInset: 2
                    )
                    .foregroundStyle(item.color)
                    .cornerRadius(AppDesign.smallCornerRadius)
                }
                .frame(height: 220)
                .chartBackground { _ in
                    VStack(spacing: 2) {
                        Text(total.currencyFormatted)
                            .font(.title3)
                            .fontWeight(.bold)
                            .contentTransition(.numericText())
                            .animation(AppMotion.cardSpring, value: total)
                            .blur(radius: maskAmounts ? 6 : 0)
                        Text(centerLabel)
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.top, 16)
    }

    // MARK: - Liste catégories ou sources (icône, nom, % • N transactions, montant, chevron)
    private var categoryListSection: some View {
        LazyVStack(spacing: 0) {
            if categorySelectionMode && !selectedCategoryIds.isEmpty {
                selectedCategoriesSummary
            }
            if selectedTab == .expenses {
                expenseCategoryListContent
            } else {
                incomeSourceListContent
            }
            if !hiddenForCurrentTab.isEmpty {
                excludedFromTotalsNavLink
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.top, 12)
        .padding(.bottom, 32)
    }

    private var selectedCategoriesSummary: some View {
        VStack(spacing: 4) {
            Text("\(selectedCategoryIds.count) catégorie\(selectedCategoryIds.count > 1 ? "s" : "") sélectionnée\(selectedCategoryIds.count > 1 ? "s" : "")")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
            Text(selectedExpenseCategoriesTotal.currencyFormatted)
                .font(.title2)
                .fontWeight(.bold)
                .foregroundStyle(AppDesign.titleColor)
                .contentTransition(.numericText())
                .animation(AppMotion.cardSpring, value: selectedExpenseCategoriesTotal)
                .blur(radius: maskAmounts ? 6 : 0)
            Text("\(selectedExpenseCategoriesTransactionCount) transaction\(selectedExpenseCategoriesTransactionCount > 1 ? "s" : "")")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.bottom, 8)
    }

    private var expenseCategoryListContent: some View {
        ForEach(vm.expensesByCategory, id: \.category.id) { item in
            ExpenseCategoryRow(
                category: item.category,
                amount: item.amount,
                count: item.transactionCount,
                periodStart: vm.selectedPeriodStart,
                periodEnd: vm.selectedPeriodEnd,
                categoryTransactions: vm.expensesByCategoryId[item.category.id] ?? [],
                totalExpenses: vm.totalExpenses,
                maskAmounts: maskAmounts,
                recurringSeriesIds: vm.recurringSeriesIds,
                selectionMode: categorySelectionMode,
                isSelected: selectedCategoryIds.contains(item.category.id),
                onToggleSelection: {
                    if selectedCategoryIds.contains(item.category.id) {
                        selectedCategoryIds.remove(item.category.id)
                    } else {
                        selectedCategoryIds.insert(item.category.id)
                    }
                }
            )
        }
    }

    private var incomeSourceListContent: some View {
        ForEach(vm.incomesBySource, id: \.source.rawValue) { item in
            IncomeSourceRow(
                source: item.source,
                amount: item.amount,
                count: item.count,
                periodStart: vm.selectedPeriodStart,
                periodEnd: vm.selectedPeriodEnd,
                sourceTransactions: vm.incomesBySourceKey[item.source.rawValue] ?? [],
                totalIncomes: vm.totalIncomes,
                maskAmounts: maskAmounts
            )
        }
    }

    private var excludedFromTotalsNavLink: some View {
        NavigationLink {
            List {
                ForEach(hiddenForCurrentTab) { tx in
                    Button {
                        transactionToEdit = tx
                    } label: {
                        TransactionRowView(
                            transaction: tx,
                            forceRecurrentDisplay: vm.recurringSeriesIds.contains(tx.id)
                                || (tx.type == .expense && tx.category?.name == "Abonnements")
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .appListStyle()
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Exclues des totaux")
            .appPageHeader()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                        .fill(AppDesign.captionColor.opacity(0.12))
                        .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                    Image(systemName: "eye.slash")
                        .font(.system(size: AppTypography.iconSizeSmall))
                        .foregroundStyle(AppDesign.captionColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Exclues des totaux")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("\(hiddenForCurrentTab.count) transaction\(hiddenForCurrentTab.count > 1 ? "s" : "")")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "list.bullet.rectangle.portrait",
            title: "Rien ici pour cette période",
            subtitle: "Les transactions apparaîtront dès la prochaine synchronisation"
        )
        .padding(.vertical, 24)
    }

    private func delete(_ transaction: Transaction) {
        modelContext.delete(transaction)
        modelContext.safeSave()
        AppEventBus.shared.emitTransactionsChanged()
    }
}


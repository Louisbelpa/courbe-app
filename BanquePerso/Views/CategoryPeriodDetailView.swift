import SwiftUI
import SwiftData

/// Détail transactions par catégorie pour une période (groupées par date)
struct CategoryPeriodDetailView: View {
    let periodStart: Date
    let periodEnd: Date
    let category: Category
    /// Transactions déjà filtrées par le parent.
    var transactions: [Transaction] = []
    /// Quand true (ex. sheet Épargne), affiche les montants en positif (+).
    var showAmountAsPositive: Bool = false
    var recurringSeriesIds: Set<UUID> = []
    var titleOverride: String? = nil

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var filtered: [Transaction] = []
    @State private var transactionToEdit: Transaction? = nil
    @State private var isSelectionMode = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showCategoryPickerForSelection = false

    @State private var rowYBounds: [Int: ClosedRange<CGFloat>] = [:]
    @State private var dragStartIndex: Int?
    @State private var dragInitialSelection: Set<UUID> = []
    @State private var dragStartWasSelected = false

    private static let categoryPeriodTxListSpace = "categoryPeriodTxList"

    private var flatOrderedTransactions: [Transaction] {
        cachedTransactionsByDay.flatMap(\.txs)
    }

    private var flatOrderedIds: [UUID] { flatOrderedTransactions.map(\.id) }

    @State private var txIdToFlatIndex: [UUID: Int] = [:]

    /// Retrait du livret (revenu « VIR DE … ») à soustraire de l'épargne.
    private func isRetraitEpargne(_ tx: Transaction) -> Bool {
        guard tx.type == .income else { return false }
        if tx.debitedFromManualAccountId != nil { return true }
        let text = "\(tx.merchant) \(tx.note)".lowercased().folding(options: .diacriticInsensitive, locale: .current)
        return SavingsOwnerStore.isOwnerIncomingTransfer(text: text)
    }

    @State private var cachedTotal: Double = 0
    @State private var cachedTransactionsByDay: [(date: Date, txs: [Transaction])] = []
    private var selectedTransactions: [Transaction] { filtered.filter { selectedIds.contains($0.id) } }

    private func recomputeCategoryPeriodCaches() {
        if showAmountAsPositive {
            cachedTotal = filtered.filter { !$0.isHidden }.reduce(0) { sum, tx in
                isRetraitEpargne(tx) ? sum - tx.amount : sum + tx.amount
            }
        } else {
            cachedTotal = filtered.filter { !$0.isHidden }.reduce(0) { $0 + $1.amount }
        }
        let cal = Calendar.current
        let grouped = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.date) }
        cachedTransactionsByDay = grouped.map { (date: $0.key, txs: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
        txIdToFlatIndex = Dictionary(
            cachedTransactionsByDay.flatMap(\.txs).enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(category.color.opacity(0.15)).frame(width: 44, height: 44)
                            Image(systemName: category.icon).foregroundStyle(category.color).font(.system(size: AppTypography.iconSizeMedium))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(titleOverride ?? category.name).font(.headline).fontWeight(.semibold)
                            Text("\(filtered.count) transaction\(filtered.count > 1 ? "s" : "")").font(.subheadline).foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Text(showAmountAsPositive ? (cachedTotal >= 0 ? "+" : "") + cachedTotal.currencyFormatted : cachedTotal.currencyFormatted)
                            .font(.title3).fontWeight(.bold)
                            .foregroundStyle(showAmountAsPositive ? (cachedTotal >= 0 ? AppDesign.accent : AppDesign.brickRed) : category.color)
                    }
                    .padding(.vertical, 4)
                }

                if filtered.isEmpty {
                    Section {
                        Text("Aucune transaction dans cette catégorie pour la période.")
                            .font(.subheadline).foregroundStyle(AppDesign.captionColor)
                            .listRowBackground(Color.clear)
                    }
                } else {
                    ForEach(cachedTransactionsByDay, id: \.date) { group in
                        Section {
                            ForEach(group.txs) { transaction in
                                transactionRow(transaction)
                            }
                        } header: {
                            Text(SharedFormatters.dayFormatter.string(from: group.date).capitalized)
                                .font(AppTypography.sectionHeader).fontWeight(.semibold).foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .background(NavigationPopGestureFix(suppressInteractivePop: isSelectionMode))
        .coordinateSpace(name: Self.categoryPeriodTxListSpace)
        .onPreferenceChange(TransactionRowIndexYBoundsKey.self) { rowYBounds = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard isSelectionMode else { return }
                    if abs(value.translation.width) > abs(value.translation.height) { return }
                    let y = value.location.y
                    if dragStartIndex == nil {
                        guard let idx = TransactionDragSelection.index(atY: y, bounds: rowYBounds) else { return }
                        dragStartIndex = idx
                        dragInitialSelection = selectedIds
                        dragStartWasSelected = selectedIds.contains(flatOrderedIds[idx])
                    }
                    guard let a = dragStartIndex,
                          let b = TransactionDragSelection.index(atY: y, bounds: rowYBounds) else { return }
                    let lo = min(a, b)
                    let hi = max(a, b)
                    TransactionDragSelection.applyRange(
                        lo: lo,
                        hi: hi,
                        orderedIds: flatOrderedIds,
                        dragInitialSelection: dragInitialSelection,
                        startWasSelected: dragStartWasSelected,
                        into: &selectedIds
                    )
                }
                .onEnded { _ in
                    dragStartIndex = nil
                    dragInitialSelection = []
                },
            // Hors sélection, le geste ne doit pas suivre chaque défilement.
            including: isSelectionMode ? .all : .subviews
        )
        .navigationTitle(titleOverride ?? category.name)
        .appPageHeader()
        .toolbar {
            AppToolbarItem(placement: .topBarLeading) {
                if isSelectionMode {
                    Button("Annuler") { selectedIds.removeAll(); isSelectionMode = false }
                }
            }
            AppToolbarItem(placement: .topBarTrailing) {
                if isSelectionMode {
                    Menu {
                        Button {
                            for t in selectedTransactions { t.isHidden = true }
                            modelContext.safeSave()
                            AppEventBus.shared.emitTransactionsChanged()
                            selectedIds.removeAll(); isSelectionMode = false
                        } label: { Label("Masquer (\(selectedIds.count))", systemImage: "eye.slash.fill") }
                        .disabled(selectedIds.isEmpty)
                        Button { showCategoryPickerForSelection = true } label: {
                            Label("Catégoriser (\(selectedIds.count))", systemImage: "tag.fill")
                        }
                        .disabled(selectedIds.isEmpty)
                    } label: { Text("Actions") }
                } else {
                    Button {
                        isSelectionMode = true
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .accessibilityLabel("Sélectionner")
                    }
                }
            }
        }
        .onAppear { filtered = transactions; recomputeCategoryPeriodCaches() }
        .onChange(of: periodStart) { _, _ in filtered = transactions; recomputeCategoryPeriodCaches() }
        .onChange(of: periodEnd) { _, _ in filtered = transactions; recomputeCategoryPeriodCaches() }
        .onChange(of: transactions) { _, new in filtered = new; recomputeCategoryPeriodCaches() }
        .onChange(of: filtered.count) { _, _ in recomputeCategoryPeriodCaches() }
        .sheet(item: $transactionToEdit) { t in
            AddTransactionView(transaction: t).onDisappear { filtered = transactions; recomputeCategoryPeriodCaches() }
        }
        .sheet(isPresented: $showCategoryPickerForSelection) { categoryPickerSheetForSelection }
    }

    @ViewBuilder
    private func transactionRow(_ transaction: Transaction) -> some View {
        HStack(spacing: 12) {
            if isSelectionMode {
                Image(systemName: selectedIds.contains(transaction.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selectedIds.contains(transaction.id) ? AppDesign.accent : AppDesign.captionColor)
            }
            TransactionRowView(
                transaction: transaction,
                displayAsCredit: showAmountAsPositive,
                signedAmountForLivret: showAmountAsPositive && isRetraitEpargne(transaction) ? -transaction.amount : nil,
                titlePrefix: showAmountAsPositive && isRetraitEpargne(transaction) ? "- " : nil,
                forceRecurrentDisplay: recurringSeriesIds.contains(transaction.id) || transaction.looksLikeForcedMonthlyRecurring,
                onEdit: { transactionToEdit = transaction }
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectionMode {
                if selectedIds.contains(transaction.id) { selectedIds.remove(transaction.id) }
                else { selectedIds.insert(transaction.id) }
            } else {
                transactionToEdit = transaction
            }
        }
        .transactionRowDragMarker(
            selectionMode: isSelectionMode,
            flatIndex: txIdToFlatIndex[transaction.id] ?? 0,
            coordinateSpace: Self.categoryPeriodTxListSpace
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if !isSelectionMode {
                Button {
                    transaction.type = .income
                    transaction.incomeSource = .other
                    transaction.category = nil
                    filtered.removeAll { $0.id == transaction.id }
                    modelContext.safeSave()
                    AppEventBus.shared.emitTransactionsChanged()
                } label: {
                    Label("Passer en revenus", systemImage: "arrow.down.circle.fill")
                }
                .tint(AppDesign.accent)
                Button {
                    transaction.isHidden.toggle(); modelContext.safeSave()
                    AppEventBus.shared.emitTransactionsChanged()
                } label: {
                    Label(transaction.isHidden ? "Inclure" : "Masquer", systemImage: transaction.isHidden ? "eye.fill" : "eye.slash.fill")
                }
                Button(role: .destructive) {
                    modelContext.delete(transaction)
                    filtered.removeAll { $0.id == transaction.id }
                    modelContext.safeSave()
                    AppEventBus.shared.emitTransactionsChanged()
                } label: { Label("Supprimer", systemImage: "trash") }
            }
        }
    }

    private var categoryPickerSheetForSelection: some View {
        NavigationStack {
            List {
                Group {
                    ForEach(categories) { cat in
                        Button {
                            for t in selectedTransactions { t.category = cat }
                            modelContext.safeSave()
                            AppEventBus.shared.emitTransactionsChanged()
                            showCategoryPickerForSelection = false
                            selectedIds.removeAll(); isSelectionMode = false
                        } label: {
                            HStack {
                                Image(systemName: cat.icon).foregroundStyle(cat.color).frame(width: 28)
                                Text(cat.name).foregroundStyle(AppDesign.titleColor)
                            }
                        }
                    }
                }
                .appRowBackground()
            }
            .navigationTitle("Catégoriser \(selectedIds.count) transaction(s)")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarLeading) {
                    Button("Annuler") { showCategoryPickerForSelection = false }
                }
            }
        }
    }
}

import SwiftUI
import SwiftData

/// Détail transactions par source de revenu pour une période (groupées par date)
struct IncomeSourcePeriodDetailView: View {
    let periodStart: Date
    let periodEnd: Date
    let source: IncomeSource
    var transactions: [Transaction] = []

    @Environment(\.modelContext) private var modelContext
    @State private var filtered: [Transaction] = []
    @State private var transactionToEdit: Transaction? = nil
    @State private var isSelectionMode = false
    @State private var selectedIds: Set<UUID> = []

    @State private var rowYBounds: [Int: ClosedRange<CGFloat>] = [:]
    @State private var dragStartIndex: Int?
    @State private var dragInitialSelection: Set<UUID> = []
    @State private var dragStartWasSelected = false

    private static let incomeSourcePeriodTxListSpace = "incomeSourcePeriodTxList"

    private var flatOrderedTransactions: [Transaction] {
        transactionsByDay.flatMap(\.txs)
    }

    private var flatOrderedIds: [UUID] { flatOrderedTransactions.map(\.id) }

    @State private var txIdToFlatIndex: [UUID: Int] = [:]

    private var total: Double { filtered.filter { !$0.isHidden }.reduce(0) { $0 + $1.amount } }

    @State private var transactionsByDay: [(date: Date, txs: [Transaction])] = []

    private func recomputeDays() {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.date) }
        transactionsByDay = grouped.map { (date: $0.key, txs: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
        txIdToFlatIndex = Dictionary(
            transactionsByDay.flatMap(\.txs).enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var body: some View {
        List {
            Group {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(AppDesign.accent.opacity(0.15)).frame(width: 44, height: 44)
                            Image(systemName: source.icon).foregroundStyle(AppDesign.accent).font(.system(size: AppTypography.iconSizeMedium))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.label).font(.headline).fontWeight(.semibold)
                            Text("\(filtered.count) transaction\(filtered.count > 1 ? "s" : "")").font(.subheadline).foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Text(total.currencyFormatted).font(.title3).fontWeight(.bold).foregroundStyle(AppDesign.income)
                    }
                    .padding(.vertical, 4)
                }

                ForEach(transactionsByDay, id: \.date) { group in
                    Section {
                        ForEach(group.txs) { transaction in
                            HStack(spacing: 12) {
                                if isSelectionMode {
                                    Image(systemName: selectedIds.contains(transaction.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(selectedIds.contains(transaction.id) ? AppDesign.accent : AppDesign.captionColor)
                                }
                                TransactionRowView(transaction: transaction, onEdit: { transactionToEdit = transaction })
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isSelectionMode {
                                    if selectedIds.contains(transaction.id) { selectedIds.remove(transaction.id) }
                                    else { selectedIds.insert(transaction.id) }
                                } else { transactionToEdit = transaction }
                            }
                            .transactionRowDragMarker(
                                selectionMode: isSelectionMode,
                                flatIndex: txIdToFlatIndex[transaction.id] ?? 0,
                                coordinateSpace: Self.incomeSourcePeriodTxListSpace
                            )
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if !isSelectionMode {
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
                    } header: {
                        Text(SharedFormatters.dayFormatter.string(from: group.date).capitalized)
                            .font(AppTypography.sectionHeader).fontWeight(.semibold).foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .background(NavigationPopGestureFix(suppressInteractivePop: isSelectionMode))
        .coordinateSpace(name: Self.incomeSourcePeriodTxListSpace)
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
        .navigationTitle(source.label)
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
                            for t in filtered where selectedIds.contains(t.id) { t.isHidden = true }
                            modelContext.safeSave()
                            AppEventBus.shared.emitTransactionsChanged()
                            selectedIds.removeAll(); isSelectionMode = false
                        } label: { Label("Masquer (\(selectedIds.count))", systemImage: "eye.slash.fill") }
                        .disabled(selectedIds.isEmpty)
                        Button {
                            for t in filtered where selectedIds.contains(t.id) { t.isHidden = false }
                            modelContext.safeSave()
                            AppEventBus.shared.emitTransactionsChanged()
                            selectedIds.removeAll(); isSelectionMode = false
                        } label: { Label("Inclure (\(selectedIds.count))", systemImage: "eye.fill") }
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
        .onAppear { filtered = transactions; recomputeDays() }
        .onChange(of: periodStart) { _, _ in filtered = transactions; recomputeDays() }
        .onChange(of: periodEnd) { _, _ in filtered = transactions; recomputeDays() }
        .onChange(of: transactions) { _, new in filtered = new; recomputeDays() }
        .onChange(of: filtered.count) { _, _ in recomputeDays() }
        .sheet(item: $transactionToEdit) { t in
            AddTransactionView(transaction: t).onDisappear { filtered = transactions; recomputeDays() }
        }
    }
}

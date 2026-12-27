import SwiftUI
import SwiftData

/// Liste d'opérations d'une période : toutes, une catégorie ou une source de revenus.
/// Recherche, sélection multiple, et modification en touchant une ligne.
struct CurveOperationsView: View {
    enum Scope: Equatable {
        case all
        case category(UUID)
        case source(IncomeSource)
    }

    private enum Kind: Hashable { case all, expenses, incomes }

    /// Copie de l'opération : rien à relire en base pendant le défilement, et sans risque si elle est supprimée.
    private struct Row: Identifiable {
        let id: UUID
        let date: Date
        let title: String
        /// Libellé de la banque, pour la recherche.
        let label: String
        let detail: String
        let icon: String?
        let color: Color
        /// Négatif pour une dépense.
        let amount: Double
        let isHidden: Bool
        let isCounted: Bool
        var isExpense: Bool { amount < 0 }
    }

    let title: String
    /// « en décembre »
    let when: String
    let scope: Scope
    let start: Date
    let end: Date
    let tone: CurveTone

    @State private var rows: [Row] = []
    @State private var isLoaded = false
    @State private var kind: Kind
    @State private var search = ""
    @State private var isSelecting = false
    @State private var selection: Set<UUID> = []
    @State private var transactionToEdit: Transaction?
    @State private var showCategoryPicker = false
    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs

    init(title: String, when: String, scope: Scope, start: Date, end: Date, tone: CurveTone, showsIncomes: Bool = false) {
        self.title = title
        self.when = when
        self.scope = scope
        self.start = start
        self.end = end
        self.tone = tone
        _kind = State(initialValue: scope == .all ? (showsIncomes ? .incomes : .expenses) : .all)
    }

    var body: some View {
        let shown = visibleRows
        CurvePage(
            title: isSelecting && !selection.isEmpty ? "\(selection.count) sélectionnée\(selection.count > 1 ? "s" : "")" : title,
            tone: tone,
            reading: reading(shown),
            values: progression(shown),
            isSoftened: true,
            isMasked: prefs.maskAmounts
        ) {
            LazyVStack(spacing: CurvePalette.cardSpacing) {
                if scope == .all {
                    CurveTabs(options: [(Kind.expenses, "Dépenses"), (Kind.incomes, "Revenus"), (Kind.all, "Tout")], selection: $kind)
                }
                searchField
                if shown.isEmpty, isLoaded {
                    Text(search.isEmpty ? "Aucune opération \(when)." : "Aucun résultat.")
                        .font(.subheadline)
                        .foregroundStyle(CurvePalette.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 20)
                }
                ForEach(days(shown), id: \.date) { day in
                    CurveCard {
                        CurveCardTitle(text: dayTitle(day.date))
                        ForEach(day.rows) { row in line(row) }
                    }
                }
            }
        }
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                Button {
                    HapticService.selection()
                    isSelecting.toggle()
                    selection = []
                } label: {
                    Image(systemName: isSelecting ? "xmark" : "checklist")
                        .foregroundStyle(tone.text)
                }
                .tint(tone.text)
                .accessibilityLabel(isSelecting ? "Annuler la sélection" : "Sélectionner")
                .disabled(rows.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) { if isSelecting { selectionBar } }
        .sheet(item: $transactionToEdit) { AddTransactionView(transaction: $0) }
        .sheet(isPresented: $showCategoryPicker) {
            RecentCategoryPickerSheet(selectedIds: selection, categories: categories) { stopSelecting() }
        }
        .onAppear(perform: load)
        .onChange(of: appEventBus.transactionsChangedToken) { load() }
    }

    // MARK: - En-tête

    private func reading(_ shown: [Row]) -> CurveReading {
        let counted = shown.filter { $0.isCounted }
        let spent = -counted.filter(\.isExpense).reduce(0) { $0 + $1.amount }
        let received = counted.filter { !$0.isExpense }.reduce(0) { $0 + $1.amount }
        let count = CurveFigure(label: "Opérations", value: "\(shown.count)")
        switch scope {
        case .source:
            return CurveReading(label: "Reçu \(when)", value: received.wholeEuros, figures: [count])
        case .category:
            let largest = counted.map { abs($0.amount) }.max() ?? 0
            return CurveReading(label: "Dépensé \(when)", value: spent.wholeEuros, figures: [
                count, CurveFigure(label: "La plus grosse", value: largest.wholeEuros)
            ])
        case .all:
            switch kind {
            case .expenses: return CurveReading(label: "Dépensé \(when)", value: spent.wholeEuros, figures: [count])
            case .incomes: return CurveReading(label: "Reçu \(when)", value: received.wholeEuros, figures: [count])
            case .all:
                return CurveReading(label: "Reste \(when)", value: (received - spent).wholeEuros, figures: [
                    CurveFigure(label: "Reçu", value: received.wholeEuros),
                    CurveFigure(label: "Dépensé", value: spent.wholeEuros)
                ])
            }
        }
    }

    /// Total cumulé, jour après jour.
    private func progression(_ shown: [Row]) -> [Double] {
        let cal = Calendar.current
        let first = cal.startOfDay(for: start)
        let last = min(end, max(Date(), shown.first?.date ?? start))
        let count = min(400, max(1, cal.dateComponents([.day], from: first, to: last).day ?? 1))
        var values = [Double](repeating: 0, count: count + 1)
        for row in shown where row.isCounted {
            let day = cal.dateComponents([.day], from: first, to: row.date).day ?? 0
            values[min(count, max(0, day))] += kind == .all && scope == .all ? row.amount : abs(row.amount)
        }
        for index in values.indices.dropFirst() { values[index] += values[index - 1] }
        return values
    }

    // MARK: - Liste

    private var visibleRows: [Row] {
        let text = search.trimmingCharacters(in: .whitespaces)
        return rows.filter { row in
            switch kind {
            case .expenses where !row.isExpense, .incomes where row.isExpense: return false
            default: break
            }
            guard !text.isEmpty else { return true }
            return row.title.localizedStandardContains(text)
                || row.label.localizedStandardContains(text)
                || row.detail.localizedStandardContains(text)
                || abs(row.amount).currencyFormatted.contains(text)
        }
    }

    private func days(_ shown: [Row]) -> [(date: Date, rows: [Row])] {
        Dictionary(grouping: shown) { Calendar.current.startOfDay(for: $0.date) }
            .map { (date: $0.key, rows: $0.value) }
            .sorted { $0.date > $1.date }
    }

    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Aujourd’hui" }
        if Calendar.current.isDateInYesterday(date) { return "Hier" }
        return CurveDates.long(date).capitalizedFirst
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(CurvePalette.dim)
            TextField("Rechercher un nom ou un montant", text: $search)
                .autocorrectionDisabled()
                .submitLabel(.done)
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(CurvePalette.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Effacer la recherche")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(CurvePalette.card, in: Capsule())
    }

    private func line(_ row: Row) -> some View {
        Button {
            if isSelecting {
                HapticService.selection()
                if selection.remove(row.id) == nil { selection.insert(row.id) }
            } else {
                transactionToEdit = transaction(row.id)
            }
        } label: {
            HStack(spacing: 12) {
                if isSelecting {
                    Image(systemName: selection.contains(row.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selection.contains(row.id) ? CurvePalette.ink : CurvePalette.dim)
                }
                CurveRow(
                    title: row.title,
                    detail: row.isHidden ? "Masquée, non comptée" : row.detail,
                    value: row.amount.signedCurrencyFormatted,
                    valueColor: row.isExpense ? CurvePalette.ink : CurvePalette.plus,
                    isMasked: prefs.maskAmounts,
                    isStruck: row.isHidden,
                    icon: row.icon,
                    iconColor: row.color,
                    hasInitial: true
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection.contains(row.id) ? .isSelected : [])
        .contextMenu {
            if !isSelecting {
                Button("Modifier", systemImage: "pencil") { transactionToEdit = transaction(row.id) }
                Button(row.isHidden ? "Afficher" : "Masquer", systemImage: row.isHidden ? "eye" : "eye.slash") {
                    change([row.id]) { $0.isHidden = !row.isHidden }
                }
                if row.isExpense {
                    Button("Passer en revenus", systemImage: "arrow.down.circle") {
                        change([row.id]) {
                            $0.type = .income
                            $0.incomeSource = .other
                            $0.category = nil
                        }
                    }
                }
                Button("Supprimer", systemImage: "trash", role: .destructive) { delete(row.id) }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 10) {
            Button { showCategoryPicker = true } label: { CurveChip(title: "Catégoriser", icon: "tag") }
            Button {
                change(selection) { $0.isHidden = true }
                stopSelecting()
            } label: { CurveChip(title: "Masquer", icon: "eye.slash") }
        }
        .buttonStyle(.plain)
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.5 : 1)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(CurvePalette.background.ignoresSafeArea())
    }

    // MARK: - Données

    private func load() {
        let from = start
        let to = end
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { $0.date >= from && $0.date < to },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 6_000
        do {
            rows = try modelContext.fetch(descriptor).compactMap(row)
            isLoaded = true
        } catch {
            AppLogger.data.error("Liste des opérations : lecture impossible — \(error.localizedDescription)")
        }
    }

    private func row(_ tx: Transaction) -> Row? {
        guard !tx.isPendingBankBooking else { return nil }
        var amount = tx.amount
        switch scope {
        case .all: break
        case .category(let id):
            guard tx.type == .expense else { return nil }
            if tx.splitItems.isEmpty {
                guard tx.category?.id == id else { return nil }
            } else {
                // Dépense ventilée : seulement la part de cette catégorie.
                let parts = tx.splitItems.filter { $0.category?.id == id }
                guard !parts.isEmpty else { return nil }
                amount = parts.reduce(0) { $0 + $1.amount }
            }
        case .source(let source):
            guard tx.countsAsIncomeInTotals, (tx.incomeSource ?? .other) == source else { return nil }
        }
        let isExpense = tx.type == .expense
        return Row(
            id: tx.id,
            date: tx.date,
            title: BankLabel.pretty(tx.listDisplayTitle),
            label: tx.listDisplayTitle,
            detail: isExpense ? tx.category?.name ?? "Sans catégorie" : tx.incomeSource?.label ?? "Revenu",
            icon: isExpense ? tx.category?.icon : (tx.incomeSource ?? .other).icon,
            color: isExpense ? tx.category?.color ?? CurvePalette.dim : CurvePalette.plus,
            amount: isExpense ? -amount : amount,
            isHidden: tx.isHidden,
            isCounted: isExpense ? !tx.isHidden : tx.countsAsIncomeInTotals
        )
    }

    private func transaction(_ id: UUID) -> Transaction? { transactions([id]).first }

    private func transactions(_ ids: Set<UUID>) -> [Transaction] {
        let list = Array(ids)
        do {
            return try modelContext.fetch(FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { list.contains($0.id) }))
        } catch {
            AppLogger.data.error("Liste des opérations : opération introuvable — \(error.localizedDescription)")
            return []
        }
    }

    private func change(_ ids: Set<UUID>, _ update: (Transaction) -> Void) {
        HapticService.lightTap()
        transactions(ids).forEach(update)
        modelContext.safeSave(origin: "CurveOperationsView.change")
        appEventBus.emitTransactionsChanged()
    }

    private func delete(_ id: UUID) {
        HapticService.mediumTap()
        rows.removeAll { $0.id == id }
        transactions([id]).forEach { modelContext.delete($0) }
        modelContext.safeSave(origin: "CurveOperationsView.delete")
        appEventBus.emitTransactionsChanged()
    }

    private func stopSelecting() {
        isSelecting = false
        selection = []
    }
}

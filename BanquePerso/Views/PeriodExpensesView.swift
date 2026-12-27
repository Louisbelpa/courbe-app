import SwiftUI
import SwiftData

struct PeriodExpensesView: View {
    let transactions: [Transaction]
    let periodStart: Date
    let periodEnd: Date
    let useSalaryDates: Bool
    let salaryDay: Int
    var recurringChargeKeys: Set<String> = []

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @Environment(ProfileManager.self) private var profileManager
    @State private var transactionToEdit: Transaction?
    @State private var selectionMode = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showCategoryPickerForPeriod = false

    /// Glissement de sélection (union / soustraction selon la ligne de départ).
    @State private var rowYBounds: [Int: ClosedRange<CGFloat>] = [:]
    @State private var dragStartIndex: Int?
    @State private var dragInitialSelection: Set<UUID> = []
    @State private var dragStartWasSelected = false

    private static let periodExpensesTxListSpace = "periodExpensesTxList"

    private var flatOrderedTransactions: [Transaction] {
        cachedGroupedByDay.flatMap(\.transactions)
    }

    private var flatOrderedIds: [UUID] { flatOrderedTransactions.map(\.id) }

    @State private var txIdToFlatIndex: [UUID: Int] = [:]

    @State private var cachedAllSorted: [Transaction] = []
    @State private var cachedGroupedByDay: [(date: Date, transactions: [Transaction])] = []
    @State private var cachedTotalExpenses: Double = 0
    @State private var cachedTotalIncome: Double = 0
    @State private var cachedSalaryAmount: Double = 0
    @State private var cachedRefundAmount: Double = 0

    private func computeSalaryStartDate() -> Date? {
        let incomeOnly = transactions.filter { $0.countsAsIncomeInTotals }
        let patterns = SalaryDetection.buildSalaryPatterns(from: incomeOnly)
        let salaryTxs = incomeOnly.filter { t in
            let label = (t.note + " " + t.merchant).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.incomeSource == .salary
                || SalaryDetection.looksLikeSalary(label: label)
                || SalaryDetection.isLikelySalary(label: label, patterns: patterns)
        }
        return salaryTxs.map(\.date).min()
    }

    private func recomputePeriodExpenseCaches() {
        let salaryStart = computeSalaryStartDate()

        let fromSalary: [Transaction]
        if let start = salaryStart {
            fromSalary = transactions.filter { $0.date >= start || $0.creditedToManualAccountId != nil }
        } else {
            fromSalary = transactions
        }

        cachedAllSorted = fromSalary.sorted { $0.date > $1.date }
        let grouped = Dictionary(grouping: cachedAllSorted) { Calendar.current.startOfDay(for: $0.date) }
        cachedGroupedByDay = grouped.sorted { $0.key > $1.key }.map { (date: $0.key, transactions: $0.value) }
        txIdToFlatIndex = Dictionary(
            cachedGroupedByDay.flatMap(\.transactions).enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        nextSalaryPrediction = computeNextSalaryPrediction()
        cachedTotalExpenses = fromSalary.filter { $0.type == .expense && !$0.isHidden }.reduce(0) { $0 + $1.amount }
        cachedTotalIncome = fromSalary.filter { $0.type == .income && !$0.isHidden }.reduce(0) { $0 + $1.amount }

        let incFromSalary = fromSalary.filter { $0.type == .income && !$0.isHidden }
        let patterns2 = SalaryDetection.buildSalaryPatterns(from: incFromSalary)
        cachedSalaryAmount = incFromSalary.filter { t in
            let label = (t.note + " " + t.merchant).trimmingCharacters(in: .whitespacesAndNewlines)
            return t.incomeSource == .salary
                || SalaryDetection.looksLikeSalary(label: label)
                || SalaryDetection.isLikelySalary(label: label, patterns: patterns2)
        }.reduce(0) { $0 + $1.amount }

        cachedRefundAmount = fromSalary.filter { $0.type == .income && !$0.isHidden && $0.incomeSource == .refund }
            .reduce(0) { $0 + $1.amount }
    }

    private var isCurrentPeriod: Bool {
        let now = Date()
        return now >= periodStart && now < periodEnd
    }

    /// Lit deux ans d'opérations : calculée à l'ouverture, jamais pendant l'affichage.
    @State private var nextSalaryPrediction: SalaryDetection.SalaryPrediction?

    private func computeNextSalaryPrediction() -> SalaryDetection.SalaryPrediction? {
        guard isCurrentPeriod else { return nil }
        guard !profileManager.isActiveProfileSalaryPeriodAnchoredElsewhere else { return nil }
        return SalaryDetection.predictNextSalary(
            from: modelContext,
            salaryDay: salaryDay,
            defaultsProfileId: profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
        )
    }

    private var periodLabel: String {
        useSalaryDates
            ? Date.livingMonthLabel(periodStart: periodStart, periodEndExclusive: periodEnd)
            : periodStart.salaryPeriodLabel(salaryDay: salaryDay)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM"
        return f
    }()

    var body: some View {
        List {
            if let prediction = nextSalaryPrediction {
                Section {
                    NextSalaryRowView(prediction: prediction)
                }
                .appRowBackground()
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
            Group {
                if cachedAllSorted.isEmpty {
                    Section {
                        Text("Aucune transaction sur cette période")
                            .foregroundStyle(AppDesign.captionColor)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    }
                } else {
                    ForEach(cachedGroupedByDay, id: \.date) { group in
                        Section {
                            ForEach(group.transactions) { tx in
                                if selectionMode {
                                    let flatIdx = txIdToFlatIndex[tx.id] ?? 0
                                    Button {
                                        if selectedIds.contains(tx.id) {
                                            selectedIds.remove(tx.id)
                                        } else {
                                            selectedIds.insert(tx.id)
                                        }
                                    } label: {
                                        HStack(spacing: 14) {
                                            Image(systemName: selectedIds.contains(tx.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 22))
                                                .foregroundStyle(selectedIds.contains(tx.id) ? AppDesign.accent : AppDesign.captionColor.opacity(0.6))
                                            transactionRowContent(tx)
                                        }
                                        .padding(.vertical, 2)
                                    }
                                    .buttonStyle(.plain)
                                    .transactionRowDragMarker(
                                        selectionMode: true,
                                        flatIndex: flatIdx,
                                        coordinateSpace: Self.periodExpensesTxListSpace
                                    )
                                } else {
                                    Button {
                                        transactionToEdit = tx
                                    } label: {
                                        transactionRowContent(tx)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } header: {
                            Text(Self.dayFormatter.string(from: group.date).capitalized)
                                .font(AppTypography.sectionHeader)
                                .fontWeight(.semibold)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .background(NavigationPopGestureFix(suppressInteractivePop: selectionMode))
        .coordinateSpace(name: Self.periodExpensesTxListSpace)
        .onPreferenceChange(TransactionRowIndexYBoundsKey.self) { rowYBounds = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard selectionMode else { return }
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
            including: selectionMode ? .all : .subviews
        )
        .onAppear {
            recomputePeriodExpenseCaches()
            UserDefaults.standard.set(0, forKey: TabBadgeKeys.scopedAnalyseKey)
            NotificationCenter.default.post(name: NSNotification.Name("reloadTabBadges"), object: nil)
        }
        .onChange(of: transactions.count) { recomputePeriodExpenseCaches() }
        .navigationTitle(selectionMode && !selectedIds.isEmpty ? "\(selectedIds.count) sélectionnée(s)" : periodLabel)
        .appPageHeader()
        .toolbar {
            if selectionMode {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") {
                        selectionMode = false
                        selectedIds = []
                    }
                    .foregroundStyle(CurveDesign.barAccent)
                }
                AppToolbarItem(placement: .primaryAction) {
                    Button {
                        showCategoryPickerForPeriod = true
                    } label: {
                        Text("Catégoriser")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(selectedIds.isEmpty ? CurveDesign.barDisabled : CurveDesign.barAccent)
                    }
                    .disabled(selectedIds.isEmpty)
                }
            } else if !cachedAllSorted.isEmpty {
                AppToolbarItem(placement: .primaryAction) {
                    Button {
                        selectionMode = true
                        selectedIds = []
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .accessibilityLabel("Sélectionner")
                    }
                }
            }
        }
        .sheet(item: $transactionToEdit) { transaction in
            AddTransactionView(transaction: transaction)
        }
        .sheet(isPresented: $showCategoryPickerForPeriod) {
            RecentCategoryPickerSheet(
                selectedIds: selectedIds,
                categories: categories
            ) {
                showCategoryPickerForPeriod = false
                selectionMode = false
                selectedIds = []
            }
        }
    }

    @ViewBuilder
    private func transactionRowContent(_ tx: Transaction) -> some View {
        TransactionRowView(
            transaction: tx,
            forceRecurrentDisplay: tx.isForceRecurrentDisplay(recurringChargeKeys: recurringChargeKeys),
            onEdit: { transactionToEdit = tx }
        )
    }
}

// MARK: - Ligne prochain salaire

private struct NextSalaryRowView: View {
    let prediction: SalaryDetection.SalaryPrediction

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM"
        return f
    }()

    private var days: Int { prediction.daysUntil }
    private var rowColor: Color {
        if days < 0  { return AppDesign.brickRed }
        if days <= 2 { return AppDesign.titleColor }
        return AppDesign.accent
    }
    private var dateStr: String { Self.dateFormatter.string(from: prediction.predictedDate) }
    private var timing: String {
        if days == 0 { return "aujourd'hui" }
        if days == 1 { return "demain" }
        if days < 0  { return "en retard de \(-days)j" }
        return "dans \(days)j"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                    .fill(rowColor.opacity(0.12))
                    .frame(width: AppDesign.iconBackgroundSizeSmall, height: AppDesign.iconBackgroundSizeSmall)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(rowColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Prochain salaire")
                    .font(AppTypography.rowTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                Text("\(dateStr) · \(timing)")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(rowColor)
            }
            Spacer()
            if prediction.confidence >= 0.65 {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(rowColor.opacity(0.6))
            }
        }
        .padding(.vertical, 6)
    }
}

import SwiftUI
import SwiftData
import Charts

/// Affiche le solde d’un livret et la liste des mouvements (débits / virements) sur ce compte.
struct AccountTransactionsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEventBus.self) private var appEventBus
    let account: Account
    @Query(sort: \Transaction.date, order: .reverse) private var allTransactions: [Transaction]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var transactionToEdit: Transaction? = nil
    @State private var selectionMode = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showCategoryPicker = false

    @State private var rowYBounds: [Int: ClosedRange<CGFloat>] = [:]
    @State private var dragStartIndex: Int?
    @State private var dragInitialSelection: Set<UUID> = []
    @State private var dragStartWasSelected = false

    private static let accountTxDragSpace = "accountTxDrag"

    /// Dérivé de `cachedPeriodFilteredGrouped` — mis à jour dans `recomputePeriodFiltered` pour éviter
    /// de reconstruire un dictionnaire à chaque frame pendant le scroll (sélection par glissement).
    @State private var cachedFlatOrderedAccountTxIds: [UUID] = []
    @State private var cachedAccountTxIdToFlatIndex: [UUID: Int] = [:]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @State private var selectedLivretPeriod = "max"
    @State private var selectedChartPoint: EvolutionChartPoint? = nil
    /// Cache des points du graphique (calcul coûteux, calculé en .task pour éviter les lags).
    @State private var cachedLivretChartPoints: [EvolutionChartPoint]? = nil
    /// Cache des transactions du compte et dérivés (évite filtres/reduce à chaque body).
    @State private var cachedAccountTransactions: [Transaction] = []
    @State private var cachedSortedGrouped: [(String, [Transaction])] = []
    @State private var cachedCalculatedBalance: Double = 0
    @State private var cachedRecurringChargeKeys: Set<String> = []
    private var recurringChargeKeys: Set<String> { cachedRecurringChargeKeys }

    private let livretPeriods: [(label: String, value: String)] = [
        ("1j", "1d"), ("1s", "1w"), ("1m", "1m"), ("3m", "3m"), ("Max", "max")
    ]

    private static let dayGroupFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.dateFormat = "EEEE d MMMM"
        return fmt
    }()

    private var startOfTomorrow: Date {
        Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    private var isManualLivretA: Bool {
        (account.finaryAccountId ?? "").isEmpty && account.isSavings
    }

    /// Montant signé pour l’affichage dans le détail du Livret A : positif = versement, négatif = retrait.
    private func signedAmountForLivret(_ tx: Transaction) -> Double {
        if tx.creditedToManualAccountId == account.id { return tx.amount }
        if tx.debitedFromManualAccountId == account.id || tx.type == .income { return -tx.amount }
        return tx.amount
    }

    /// Transactions du compte (lecture depuis le cache mis à jour dans onAppear/onChange).
    private var accountTransactions: [Transaction] { cachedAccountTransactions }

    private func updateAccountTransactionsCache() {
        let list: [Transaction]
        let accountId = account.id
        // Single pass through allTransactions (au lieu de 2-3 passes séparées)
        if isManualLivretA {
            list = allTransactions.filter { tx in
                let text = "\(tx.merchant) \(tx.note)"
                return Transaction.isTransferToLivret(text: text)
                    || Transaction.isTransferFromLivret(text: text)
                    || tx.creditedToManualAccountId == accountId
                    || tx.debitedFromManualAccountId == accountId
            }
        } else {
            var out: [Transaction] = []
            for tx in allTransactions {
                if tx.account?.id == accountId || tx.creditedToManualAccountId == accountId {
                    out.append(tx)
                }
            }
            out.sort { $0.date > $1.date }
            list = out
        }
        // Rebuild recurring charge keys dans la même passe
        var recurringKeys: Set<String> = []
        for tx in allTransactions where tx.isRecurrent && tx.type == .expense && !tx.isHidden {
            recurringKeys.insert(Transaction.recurringDisplayKey(for: tx))
        }
        cachedRecurringChargeKeys = recurringKeys
        cachedAccountTransactions = list
        let dict = Dictionary(grouping: list, by: { groupKey(for: $0) })
        cachedSortedGrouped = dict.sorted { (a, b) in
            (a.value.first?.date ?? .distantPast) > (b.value.first?.date ?? .distantPast)
        }
        if isManualLivretA {
            let asOf = account.manualBalanceAsOfDate ?? .distantPast
            cachedCalculatedBalance = account.balance + list
                .filter { $0.date >= asOf }
                .reduce(0) { sum, tx in
                    let signed: Double
                    if tx.creditedToManualAccountId == account.id {
                        signed = tx.amount
                    } else if tx.debitedFromManualAccountId == account.id || tx.type == .income {
                        signed = -tx.amount
                    } else {
                        signed = tx.amount
                    }
                    return sum + signed
                }
        } else {
            cachedCalculatedBalance = list.filter { !$0.isHidden }.reduce(0) { sum, t in
                if t.creditedToManualAccountId == account.id { return sum + t.amount }
                return sum + (t.type == .income ? t.amount : -t.amount)
            }
        }
    }

    private func groupKey(for t: Transaction) -> String {
        let label = Self.dayGroupFormatter.string(from: t.date).capitalized
        if t.date >= startOfTomorrow {
            // Enable Banking CIC (OTHR) : on n’a pas toujours de date "prévue" exploitable.
            // Pour éviter d’afficher une date trompeuse, on masque la date pour les transactions OTHR.
            if (t.bankTransactionStatus ?? "").uppercased() == "OTHR" {
                return "À venir"
            }
            return "À venir — \(label)"
        }
        return label
    }

    private var sortedGrouped: [(String, [Transaction])] { cachedSortedGrouped }

    /// Date de début correspondant à la pilule de période sélectionnée (nil = Max = tout afficher).
    private var periodStartDate: Date? {
        let cal = Calendar.current
        let days: Int? = {
            switch selectedLivretPeriod {
            case "1d": return 2
            case "1w": return 7
            case "1m": return 30
            case "3m": return 90
            case "1y": return 365
            case "max": return nil
            default: return nil
            }
        }()
        guard let d = days, let start = cal.date(byAdding: .day, value: -d, to: Date()) else { return nil }
        return cal.startOfDay(for: start)
    }

    @State private var cachedPeriodFilteredGrouped: [(String, [Transaction])] = []

    private var periodFilteredGrouped: [(String, [Transaction])] { cachedPeriodFilteredGrouped }

    private func recomputeFlatIndicesFromPeriodList() {
        let ids = cachedPeriodFilteredGrouped.flatMap(\.1).map(\.id)
        cachedFlatOrderedAccountTxIds = ids
        if ids.isEmpty {
            cachedAccountTxIdToFlatIndex = [:]
        } else {
            cachedAccountTxIdToFlatIndex = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
        }
    }

    private func recomputePeriodFiltered() {
        if periodStartDate == nil {
            cachedPeriodFilteredGrouped = sortedGrouped
        } else if let start = periodStartDate {
            cachedPeriodFilteredGrouped = sortedGrouped.compactMap { (dateString, txs) in
                let filtered = txs.filter { $0.date >= start }
                return filtered.isEmpty ? nil : (dateString, filtered)
            }
        }
        recomputeFlatIndicesFromPeriodList()
    }

    /// Solde (lecture depuis le cache).
    private var calculatedBalance: Double { cachedCalculatedBalance }

    /// Solde à la fin du jour D, recalculé à partir des transactions après D (utilise le cache des transactions).
    private func balanceAtEndOfDay(_ date: Date) -> Double {
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: date)
        guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { return cachedCalculatedBalance }
        let txsAfter = cachedAccountTransactions.filter { tx in
            guard tx.date >= endOfDay else { return false }
            if isManualLivretA { return true }
            return !tx.isHidden
        }
        let netAfter = txsAfter.reduce(0.0) { sum, tx in
            let signed: Double
            if tx.creditedToManualAccountId == account.id { signed = tx.amount }
            else if tx.debitedFromManualAccountId == account.id || tx.type == .income { signed = -tx.amount }
            else { signed = tx.amount }
            return sum + signed
        }
        return cachedCalculatedBalance - netAfter
    }

    /// Points du graphique d’évolution du solde du livret selon la période.
    private func computeLivretChartPoints() -> [EvolutionChartPoint] {
        let cal = Calendar.current
        let days: Int? = {
            switch selectedLivretPeriod {
            case "1d": return 2
            case "1w": return 7
            case "1m": return 30
            case "3m": return 90
            case "1y": return 365
            case "max": return nil
            default: return nil
            }
        }()
        let rangeStart: Date
        if let d = days, let start = cal.date(byAdding: .day, value: -d, to: Date()) {
            rangeStart = cal.startOfDay(for: start)
        } else {
            let visibleForRange = isManualLivretA ? accountTransactions : accountTransactions.filter { !$0.isHidden }
            let firstTx = visibleForRange.min(by: { $0.date < $1.date })
            rangeStart = firstTx.map { cal.startOfDay(for: $0.date) } ?? cal.date(byAdding: .day, value: -30, to: Date())!
        }
        let today = cal.startOfDay(for: Date())
        let txs = (isManualLivretA ? accountTransactions : accountTransactions.filter { !$0.isHidden })
            .sorted(by: { $0.date < $1.date })
        let balance = calculatedBalance

        if txs.isEmpty {
            if balance > 0, let yesterday = cal.date(byAdding: .day, value: -1, to: today) {
                return [
                    EvolutionChartPoint(date: yesterday, value: balance),
                    EvolutionChartPoint(date: today, value: balance)
                ]
            }
            return []
        }

        var prefixSum: [Double] = [0]
        for tx in txs {
            let signed: Double
            if tx.creditedToManualAccountId == account.id { signed = tx.amount }
            else if tx.debitedFromManualAccountId == account.id || tx.type == .income { signed = -tx.amount }
            else { signed = tx.amount }
            prefixSum.append((prefixSum.last ?? 0) + signed)
        }
        let totalNet = prefixSum.last ?? 0

        var datesToCompute: [Date] = []
        var d = rangeStart
        while d <= today {
            datesToCompute.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
        }
        if datesToCompute.count > 180 {
            let step = max(1, datesToCompute.count / 180)
            datesToCompute = datesToCompute.enumerated().compactMap { $0.offset % step == 0 ? $0.element : nil }
        }

        var points: [EvolutionChartPoint] = []
        var txIndex = 0
        for date in datesToCompute {
            let startOfDay = cal.startOfDay(for: date)
            guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { continue }
            while txIndex < txs.count && txs[txIndex].date < endOfDay { txIndex += 1 }
            let runningBefore = prefixSum[txIndex]
            let netAfter = totalNet - runningBefore
            points.append(EvolutionChartPoint(date: startOfDay, value: balance - netAfter))
        }
        if points.count >= 2 { return points }
        if balance > 0, let yesterday = cal.date(byAdding: .day, value: -1, to: today) {
            return [
                EvolutionChartPoint(date: yesterday, value: balance),
                EvolutionChartPoint(date: today, value: balance)
            ]
        }
        return []
    }

    private func livretPeriodEvolution(from points: [EvolutionChartPoint]) -> (amount: Double, percent: Double?)? {
        guard let first = points.first, let last = points.last else { return nil }
        let amount = last.value - first.value
        let base = first.value
        let percent = base > 0 ? (amount / base) * 100 : nil
        return (amount, percent)
    }

    /// Carte style Bourse / Épargne : fond vert, solde, évolution, sélecteur de période.
    private var livretTotalCard: some View {
        let showingSelectedPoint = selectedChartPoint != nil
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                Spacer()
                Text("SOLDE")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .tracking(AppTypography.metricLabelTracking)
                Spacer()
            }
            Text((showingSelectedPoint ? selectedChartPoint!.value : calculatedBalance).currencyFormatted)
                .font(AppTypography.fontAmountLarge)
                .foregroundStyle(.white)
                .blur(radius: maskAmounts ? 6 : 0)
                .frame(maxWidth: .infinity)
            Group {
                if showingSelectedPoint {
                    let selectedValue = selectedChartPoint!.value
                    let variation = calculatedBalance - selectedValue
                    VStack(alignment: .center, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: variation >= 0 ? "arrow.up.right" : "arrow.down.right")
                                .font(.caption2)
                            Text(variation >= 0 ? "+\(variation.currencyFormatted)" : variation.currencyFormatted)
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Text("depuis ce jour")
                                .font(.caption)
                                .foregroundStyle(AppDesign.onAccentSecondary)
                        }
                        .foregroundStyle(AppDesign.onAccentSecondary)
                        Text(selectedChartPoint!.date, format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                            .font(.caption)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                    }
                } else if let evo = livretPeriodEvolution(from: cachedLivretChartPoints ?? []) {
                    HStack(spacing: 4) {
                        Image(systemName: evo.amount >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.caption2)
                        Text("\(evo.amount >= 0 ? "+" : "")\(evo.amount.currencyFormatted)")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        if let pct = evo.percent {
                            Text("(\(pct >= 0 ? "+" : "")\(String(format: "%.1f", pct))%)")
                                .font(.caption)
                        }
                    }
                    .foregroundStyle(AppDesign.onAccentSecondary)
                }
            }
            .frame(height: 44)
            .frame(maxWidth: .infinity, alignment: .center)
            if (cachedLivretChartPoints?.count ?? 0) >= 2 {
                HStack(spacing: 6) {
                    ForEach(livretPeriods, id: \.value) { p in
                        Button {
                            selectedLivretPeriod = p.value
                        } label: {
                            Text(p.label)
                                .font(.caption)
                                .fontWeight(selectedLivretPeriod == p.value ? .semibold : .regular)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(selectedLivretPeriod == p.value ? AppDesign.accent : AppDesign.onAccentSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(selectedLivretPeriod == p.value ? Color.white : Color.white.opacity(0.15))
                        .clipShape(Capsule())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppDesign.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .fill(AppDesign.accentGradient)
        )
        .cardShadow()
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                // Carte solde
                livretTotalCard

                // Graphique
                if let points = cachedLivretChartPoints, points.count >= 2 {
                    EvolutionChartView(
                        points: points,
                        selectedPoint: $selectedChartPoint,
                        showXAxis: true,
                        height: 200,
                        useCardStyle: true,
                        showRangeCaption: true
                    )
                } else if cachedLivretChartPoints == nil, calculatedBalance != 0 {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }

                // Barre de sélection
                if selectionMode {
                    HStack {
                        Button("Annuler") {
                            selectionMode = false
                            selectedIds = []
                        }
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)

                        Spacer()

                        Text("\(selectedIds.count) sélectionnée(s)")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)

                        Spacer()

                        Button(selectedIds.isEmpty ? "Catégoriser" : "Catégoriser (\(selectedIds.count))") {
                            showCategoryPicker = true
                        }
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(selectedIds.isEmpty ? AppDesign.captionColor : AppDesign.accent)
                        .disabled(selectedIds.isEmpty)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(AppDesign.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                }

                // Transactions (format standard : une seule grande carte)
                transactionsList
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .background(AppDesign.background)
        .background(NavigationPopGestureFix(suppressInteractivePop: selectionMode))
        .refreshable {
            await AppMotion.waitForPullAnimation()
            updateAccountTransactionsCache()
            recomputePeriodFiltered()
        }
        .navigationTitle(account.name)
        .appPageHeader()
        .onAppear {
            if isManualLivretA {
                EnableBankingService.syncManualLivretCredits(modelContext: modelContext, targetLivretId: account.id)
            }
            updateAccountTransactionsCache()
            recomputePeriodFiltered()
        }
        .onChange(of: allTransactions.count) { _, _ in updateAccountTransactionsCache(); recomputePeriodFiltered() }
        .onChange(of: account.id) { _, _ in updateAccountTransactionsCache(); recomputePeriodFiltered() }
        .onChange(of: appEventBus.didDeleteAllDataToken) {
            transactionToEdit = nil
            cachedAccountTransactions = []
            cachedSortedGrouped = []
            cachedCalculatedBalance = 0
            cachedPeriodFilteredGrouped = []
            cachedFlatOrderedAccountTxIds = []
            cachedAccountTxIdToFlatIndex = [:]
        }
        .task {
            await Task.yield()
            cachedLivretChartPoints = computeLivretChartPoints()
        }
        .onChange(of: selectedLivretPeriod) { _, _ in
            recomputePeriodFiltered()
            Task { @MainActor in
                await Task.yield()
                cachedLivretChartPoints = computeLivretChartPoints()
            }
        }
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                if selectionMode {
                    EmptyView()
                } else if !accountTransactions.isEmpty {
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
        .sheet(isPresented: $showCategoryPicker) {
            AccountCategoryPickerSheet(
                selectedIds: selectedIds,
                categories: categories
            ) {
                showCategoryPicker = false
                selectionMode = false
                selectedIds = []
            }
        }
    }

    @ViewBuilder
    private var transactionsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if periodFilteredGrouped.isEmpty {
                Text(isManualLivretA
                    ? "Aucune transaction trouvée.\nLes virements vers le livret et les retraits détectés automatiquement apparaîtront ici."
                    : "Aucun mouvement sur ce livret.")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
            } else {
                // Paresseux et sans ombre portée : tout l'historique du compte est dans cette carte, la construire
                // en entier (et l'aplatir pour l'ombre) faisait saccader le défilement.
                LazyVStack(spacing: 0) {
                    ForEach(Array(periodFilteredGrouped.enumerated()), id: \.element.0) { groupIndex, group in
                        let dateString = group.0
                        let transactions = group.1
                        
                        // `Group` et non `VStack` : chaque ligne reste chargée à la demande, même un jour chargé.
                        Group {
                            HStack {
                                Text(dateString)
                                    .font(AppTypography.sectionHeader)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(AppDesign.captionColor)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.top, groupIndex == 0 ? 16 : 24)
                            .padding(.bottom, 8)
                            .background(AppDesign.cardBackground)
                            
                            ForEach(Array(transactions.enumerated()), id: \.element.id) { index, transaction in
                                Button {
                                    if selectionMode {
                                        if selectedIds.contains(transaction.id) {
                                            selectedIds.remove(transaction.id)
                                        } else {
                                            selectedIds.insert(transaction.id)
                                        }
                                    } else {
                                        transactionToEdit = transaction
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        if selectionMode {
                                            Image(systemName: selectedIds.contains(transaction.id) ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(selectedIds.contains(transaction.id) ? AppDesign.accent : AppDesign.captionColor)
                                                .padding(.leading, 12)
                                        }
                                        TransactionRowView(
                                            transaction: transaction,
                                            displayAsCredit: account.isSavings,
                                            signedAmountForLivret: isManualLivretA ? signedAmountForLivret(transaction) : nil,
                                            titlePrefix: isManualLivretA && signedAmountForLivret(transaction) < 0 ? "- " : nil,
                                            forceRecurrentDisplay: transaction.isForceRecurrentDisplay(recurringChargeKeys: recurringChargeKeys),
                                            onEdit: { transactionToEdit = transaction }
                                        )
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                    }
                                }
                                .buttonStyle(.plain)
                                .background(AppDesign.cardBackground)
                                .transactionRowDragMarker(
                                    selectionMode: selectionMode,
                                    flatIndex: cachedAccountTxIdToFlatIndex[transaction.id] ?? 0,
                                    coordinateSpace: Self.accountTxDragSpace
                                )

                                if index < transactions.count - 1 || groupIndex < periodFilteredGrouped.count - 1 {
                                    Divider()
                                        .padding(.leading, selectionMode ? 56 : 16)
                                        .background(AppDesign.cardBackground)
                                }
                            }
                        }
                    }
                }
                .coordinateSpace(name: Self.accountTxDragSpace)
                .onPreferenceChange(TransactionRowIndexYBoundsKey.self) { rowYBounds = $0 }
                .simultaneousGestureWhen(selectionMode) {
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            if abs(value.translation.width) > abs(value.translation.height) { return }
                            let y = value.location.y
                            if dragStartIndex == nil {
                                guard let idx = TransactionDragSelection.index(atY: y, bounds: rowYBounds) else { return }
                                dragStartIndex = idx
                                dragInitialSelection = selectedIds
                                dragStartWasSelected = selectedIds.contains(cachedFlatOrderedAccountTxIds[idx])
                            }
                            guard let a = dragStartIndex,
                                  let b = TransactionDragSelection.index(atY: y, bounds: rowYBounds) else { return }
                            let lo = min(a, b)
                            let hi = max(a, b)
                            TransactionDragSelection.applyRange(
                                lo: lo,
                                hi: hi,
                                orderedIds: cachedFlatOrderedAccountTxIds,
                                dragInitialSelection: dragInitialSelection,
                                startWasSelected: dragStartWasSelected,
                                into: &selectedIds
                            )
                        }
                        .onEnded { _ in
                            dragStartIndex = nil
                            dragInitialSelection = []
                        }
                }
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            }
        }
    }
}

// MARK: - Sheet catégorie en masse (vue solde bancaire)
private struct AccountCategoryPickerSheet: View {
    let selectedIds: Set<UUID>
    let categories: [Category]
    let onDone: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(categories) { category in
                Button {
                    applyCategory(category)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                                .fill(category.color.opacity(0.2))
                                .frame(width: 36, height: 36)
                            Image(systemName: category.icon)
                                .font(.system(size: AppTypography.iconSizeSmall))
                                .foregroundStyle(category.color)
                        }
                        Text(category.name)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
            }
            .navigationTitle("Catégoriser")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
    }

    private func applyCategory(_ category: Category) {
        guard !selectedIds.isEmpty else { dismiss(); return }
        let ids = Array(selectedIds)
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in ids.contains(t.id) },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = ids.count
        let transactions = (try? modelContext.fetch(descriptor)) ?? []
        for tx in transactions where tx.type == .expense {
            tx.category = category
        }
        modelContext.safeSave()
        AppEventBus.shared.emitTransactionsChanged()
        onDone()
        dismiss()
    }
}

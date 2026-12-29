import SwiftUI
import SwiftData
import Charts

// MARK: - Extension FinaryAccount (icône par type de compte)

extension FinaryAccount {
    var iconName: String {
        let t = (accountType ?? "").lowercased()
        if t.contains("pea") { return "chart.line.uptrend.xyaxis" }
        if t.contains("pee") || t.contains("per") { return "briefcase.fill" }
        return "banknote.fill"
    }
}

// MARK: - Détail épargne (livrets + Finary)

struct EpargneDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var finaryAccounts: [FinaryAccount]
    @Query(sort: \EpargneSnapshot.date, order: .forward) private var epargneSnapshots: [EpargneSnapshot]
    @Query(sort: \PortfolioSnapshot.date, order: .forward) private var portfolioSnapshots: [PortfolioSnapshot]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }
    @State private var selectedEpargnePeriod = "1w"
    @State private var selectedEpargneChartPoint: EvolutionChartPoint? = nil
    @State private var cachedEpargnePoints: [EpargnePoint]? = nil
    @State private var manualLivretBalances: [UUID: Double] = [:]

    private var savingsAccounts: [Account] {
        accounts.filter {
            $0.showInEpargneSection && !$0.isHidden
            && ($0.finaryAccountId == nil || $0.isSavings)
        }
    }
    private func displayedBalance(for account: Account) -> Double {
        let isManual = (account.finaryAccountId ?? "").isEmpty && account.isSavings
        if isManual, let bal = manualLivretBalances[account.id] { return bal }
        return account.balance
    }
    private var totalEpargne: Double {
        savingsAccounts.reduce(0) { $0 + displayedBalance(for: $1) }
    }
    private var totalFinary: Double {
        finaryAccounts.filter { !$0.isHidden && $0.isInvestment }.reduce(0) { $0 + $1.balance }
    }
    private var totalEpargneDisplay: Double {
        totalEpargne + totalFinary
    }

    private struct EpargnePoint: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    private let epargnePeriods: [(label: String, value: String)] = [
        ("1j", "1d"), ("1s", "1w"), ("1m", "1m"), ("3m", "3m"), ("1a", "1y"), ("Max", "max")
    ]

    private var epargnePerformanceLabel: String {
        switch selectedEpargnePeriod {
        case "1d": return "Performance journalière"
        case "1w": return "Performance hebdo"
        case "1m": return "Performance mensuelle"
        case "3m": return "Performance 3 mois"
        case "1y": return "Performance annuelle"
        case "max": return "Performance globale"
        default: return "Performance"
        }
    }

    private func finaryPerformanceLine(for account: FinaryAccount) -> String? {
        guard let upnl = account.upnl else { return nil }
        let cost = account.balance - upnl
        guard cost > 0 else { return nil }
        let pct = (upnl / cost) * 100
        return "Depuis achat : \(pct >= 0 ? "+" : "")\(String(format: "%.1f", pct)) %"
    }

    private func computeEpargneChartPoints() async -> [EpargnePoint] {
        guard !Task.isCancelled else { return [] }
        let cal = Calendar.current
        let days: Int? = {
            switch selectedEpargnePeriod {
            case "1d": return 2
            case "1w": return 7
            case "1m": return 30
            case "3m": return 90
            case "1y": return 365
            case "max": return nil
            default: return nil
            }
        }()
        let today = cal.startOfDay(for: Date())
        let rangeStart: Date = {
            if let d = days, let start = cal.date(byAdding: .day, value: -d, to: today) {
                return cal.startOfDay(for: start)
            }
            let manualAsOf = savingsAccounts.filter { ($0.finaryAccountId ?? "").isEmpty }.compactMap(\.manualBalanceAsOfDate).min()
            let earliestEpargne = epargneSnapshots.first.map { cal.startOfDay(for: $0.date) }
            let earliestPortfolio = portfolioSnapshots.first.map { cal.startOfDay(for: $0.date) }
            var allTxDescriptor = FetchDescriptor<Transaction>(
                sortBy: [SortDescriptor(\.date, order: .forward)]
            )
            allTxDescriptor.fetchLimit = 1
            let earliestTx = (try? modelContext.fetch(allTxDescriptor))?.first.map { cal.startOfDay(for: $0.date) }

            let candidates = [manualAsOf, earliestEpargne, earliestPortfolio, earliestTx].compactMap { $0 }
            if let minDate = candidates.min() {
                return minDate
            }
            return cal.date(byAdding: .day, value: -365, to: today) ?? today
        }()

        var epargneByDate: [Date: Double] = [:]
        for s in epargneSnapshots where s.date >= rangeStart && s.date <= today {
            epargneByDate[cal.startOfDay(for: s.date)] = s.total
        }
        for s in portfolioSnapshots where s.date >= rangeStart && s.date <= today {
            let d = cal.startOfDay(for: s.date)
            if epargneByDate[d] == nil {
                epargneByDate[d] = s.total
            }
        }

        var rangeDates = Set<Date>()
        var current = rangeStart
        while current <= today {
            rangeDates.insert(cal.startOfDay(for: current))
            guard let next = cal.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        var allDates = rangeDates
        for s in portfolioSnapshots {
            let d = cal.startOfDay(for: s.date)
            if d >= rangeStart && d <= today { allDates.insert(d) }
        }
        for d in epargneByDate.keys { allDates.insert(d) }
        allDates.insert(today)

        let sortedAll = allDates.sorted(by: <)
        let cappedDates: Set<Date> = {
            guard sortedAll.count > 180 else { return allDates }
            let step = max(1, sortedAll.count / 178)
            var indices = Set(stride(from: 0, to: sortedAll.count, by: step).map { $0 })
            indices.insert(0)
            indices.insert(sortedAll.count - 1)
            return Set(indices.map { sortedAll[$0] })
        }()

        let livretByDate = await livretTotalsByDateAsync(dates: cappedDates, rangeStart: rangeStart)
        guard !Task.isCancelled else { return [] }

        func portfolioTotal(at date: Date) -> Double {
            let d = cal.startOfDay(for: date)
            let nearest = portfolioSnapshots.last { cal.startOfDay(for: $0.date) <= d }
            return nearest?.total ?? 0
        }

        var points: [EpargnePoint] = []
        for date in cappedDates.sorted(by: <) {
            let d = cal.startOfDay(for: date)
            let livret = livretByDate[d] ?? totalEpargne
            let computed = livret + portfolioTotal(at: date)
            let value: Double
            if let total = epargneByDate[d], total > 0 {
                value = total
            } else {
                value = computed
            }
            points.append(EpargnePoint(date: d, value: value))
        }
        guard !Task.isCancelled else { return [] }
        points.sort { $0.date < $1.date }

        if points.count >= 2 { return points }
        guard totalEpargneDisplay > 0 else { return [] }
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today) else { return [] }
        return [
            EpargnePoint(date: yesterday, value: totalEpargneDisplay),
            EpargnePoint(date: today, value: totalEpargneDisplay)
        ]
    }

    private func livretTotalsByDateAsync(dates: Set<Date>, rangeStart: Date) async -> [Date: Double] {
        let cal = Calendar.current
        var result: [Date: Double] = [:]
        for d in dates { result[cal.startOfDay(for: d)] = 0 }
        guard !savingsAccounts.isEmpty else { return result }

        let manualAccountIds = Set(savingsAccounts.filter { ($0.finaryAccountId ?? "").isEmpty && $0.isSavings }.map(\.id))

        let earliestAsOf = savingsAccounts
            .filter { manualAccountIds.contains($0.id) }
            .compactMap(\.manualBalanceAsOfDate)
            .min() ?? rangeStart
        let fetchStart = min(rangeStart, earliestAsOf)

        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { tx in
                tx.date >= fetchStart
            },
            sortBy: [SortDescriptor(\.date, order: .forward)]
        )
        descriptor.fetchLimit = 5_000
        let allFetched = (try? modelContext.fetch(descriptor)) ?? []

        let byLabelTxs = allFetched.filter { tx in
            let text = "\(tx.merchant) \(tx.note)"
            return Transaction.isTransferToLivret(text: text)
        }

        for account in savingsAccounts {
            let accountId = account.id
            let isManualLivret = manualAccountIds.contains(accountId)

            let txs: [Transaction]
            if isManualLivret {
                let asOf = account.manualBalanceAsOfDate ?? .distantPast
                let livretFetchStart = min(rangeStart, asOf)
                let credited = allFetched.filter { $0.date >= livretFetchStart && $0.creditedToManualAccountId == accountId }
                let debited = allFetched.filter { $0.date >= livretFetchStart && $0.debitedFromManualAccountId == accountId }
                let labelMatched = byLabelTxs.filter { $0.date >= livretFetchStart }
                var merged = credited
                var seenIds = Set(credited.map(\.id))
                for tx in debited where !seenIds.contains(tx.id) { merged.append(tx); seenIds.insert(tx.id) }
                for tx in labelMatched where !seenIds.contains(tx.id) { merged.append(tx); seenIds.insert(tx.id) }
                merged.sort { $0.date < $1.date }
                txs = merged
            } else {
                txs = allFetched.filter { $0.date >= rangeStart && $0.account?.id == accountId && !$0.isHidden }
            }

            if txs.isEmpty {
                let bal = account.balance
                for d in dates { result[cal.startOfDay(for: d), default: 0] += bal }
            } else if isManualLivret {
                let asOf = account.manualBalanceAsOfDate ?? .distantPast
                func signedForLivret(_ tx: Transaction) -> Double {
                    if tx.creditedToManualAccountId == accountId { return tx.amount }
                    if tx.debitedFromManualAccountId == accountId || tx.type == .income { return -tx.amount }
                    return tx.amount
                }
                let txsAfterAsOf = txs.filter { $0.date > asOf }
                let txsBeforeAsOfIncl = txs.filter { $0.date <= asOf }.sorted(by: { $0.date < $1.date })
                var suffixSum: [Double] = []
                var run: Double = 0
                for tx in txsBeforeAsOfIncl.reversed() {
                    run += signedForLivret(tx)
                    suffixSum.append(run)
                }
                suffixSum.reverse()
                var prefixSum: [Double] = [0]
                for tx in txsAfterAsOf {
                    prefixSum.append((prefixSum.last ?? 0) + signedForLivret(tx))
                }
                let sortedDates = dates.sorted(by: <)
                var txIndex = 0
                for date in sortedDates {
                    let startOfDay = cal.startOfDay(for: date)
                    if startOfDay < asOf {
                        // Pour les livrets manuels, on démarre le calcul à la date asOf
                        result[startOfDay, default: 0] += 0
                        continue
                    }
                    guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { continue }
                    while txIndex < txsAfterAsOf.count && txsAfterAsOf[txIndex].date < endOfDay { txIndex += 1 }
                    let sumUpToEndOfDay = prefixSum[txIndex]
                    let balanceAt = account.balance + sumUpToEndOfDay
                    result[startOfDay, default: 0] += balanceAt
                }
            } else {
                var prefixSum: [Double] = [0]
                for tx in txs {
                    let signed = tx.type == .income ? tx.amount : -tx.amount
                    prefixSum.append((prefixSum.last ?? 0) + signed)
                }
                let totalNet = prefixSum.last ?? 0
                let sortedDates = dates.sorted(by: <)
                var txIndex = 0
                for date in sortedDates {
                    let startOfDay = cal.startOfDay(for: date)
                    guard let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) else { continue }
                    while txIndex < txs.count && txs[txIndex].date < endOfDay { txIndex += 1 }
                    let runningNetBeforeEndOfDay = prefixSum[txIndex]
                    let netAfter = totalNet - runningNetBeforeEndOfDay
                    let balanceAt = account.balance - netAfter
                    result[startOfDay, default: 0] += balanceAt
                }
            }
            await Task.yield()
            if Task.isCancelled { return result }
        }
        return result
    }

    private func epargnePeriodEvolution(from points: [EpargnePoint]) -> (amount: Double, percent: Double?)? {
        guard let first = points.first, let last = points.last else { return nil }
        let amount = last.value - first.value
        let base = first.value
        let percent = base > 0 ? (amount / base) * 100 : nil
        return (amount, percent)
    }

    // MARK: - Cartes comptes épargne (livrets + Finary) alignées sur PortfolioView

    private func savingsAccountCard(account: Account) -> some View {
        let balance = displayedBalance(for: account)
        let pct: Double? = totalEpargneDisplay > 0 ? (balance / totalEpargneDisplay) * 100 : nil
        let iconColor = AppDesign.accent

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(iconColor.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Image(systemName: "banknote.fill")
                        .font(.system(size: AppTypography.iconSizeMedium, weight: .medium))
                        .foregroundStyle(iconColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(2)
                    if let pct {
                        Text("\(Int(round(pct))) % du patrimoine")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(balance.currencyFormatted)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                        .blur(radius: maskAmounts ? 6 : 0)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .stroke(AppDesign.captionColor.opacity(0.12), lineWidth: 1)
        )
        .cardShadow()
    }

    private func finarySavingsCard(account: FinaryAccount) -> some View {
        let pct: Double? = totalEpargneDisplay > 0 ? (account.balance / totalEpargneDisplay) * 100 : nil
        let iconColor = AppDesign.accent

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(iconColor.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Image(systemName: account.iconName)
                        .font(.system(size: AppTypography.iconSizeMedium, weight: .medium))
                        .foregroundStyle(iconColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.name)
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(2)
                    if let sub = account.displaySubtitle {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    if let line = finaryPerformanceLine(for: account) {
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(account.upnl ?? 0 >= 0 ? AppDesign.accent : AppDesign.brickRed)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(account.balance.currencyFormatted)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                        .blur(radius: maskAmounts ? 6 : 0)
                    if let pct {
                        Text("\(Int(round(pct))) % du patrimoine")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .stroke(AppDesign.captionColor.opacity(0.12), lineWidth: 1)
        )
        .cardShadow()
    }

    var body: some View {
        Group {
            if CurveDesign.isActive { curvePage } else { classicPage }
        }
        .refreshable { updateManualBalances() }
        .onAppear {
            updateManualBalances()
            Task { saveEpargneSnapshotIfNeeded() }
        }
        .task(id: selectedEpargnePeriod) {
            let points = await computeEpargneChartPoints()
            if !Task.isCancelled { cachedEpargnePoints = points }
        }
    }

    private func updateManualBalances() {
        EnableBankingService.syncManualLivretCredits(modelContext: modelContext)
        var balances: [UUID: Double] = [:]
        for acc in savingsAccounts where (acc.finaryAccountId ?? "").isEmpty && acc.isSavings {
            balances[acc.id] = EnableBankingService.computedBalanceForManualLivret(account: acc, modelContext: modelContext)
        }
        manualLivretBalances = balances
    }

    // MARK: - Affichage en courbe

    private var curvePage: some View {
        let total = totalEpargneDisplay
        let history = (cachedEpargnePoints ?? []).map { EvolutionChartPoint(date: $0.date, value: $0.value) }
        let investments = finaryAccounts.filter { !$0.isHidden && $0.isInvestment }.sorted { $0.balance > $1.balance }
        return CurveEvolutionPage(
            title: "Mon épargne",
            label: investments.isEmpty ? "Ton épargne" : "Épargne et bourse",
            total: total,
            history: history,
            change: history.first.map { total - $0.value },
            periods: epargnePeriods.map(\.value),
            period: $selectedEpargnePeriod
        ) {
            if !savingsAccounts.isEmpty {
                CurveCard {
                    CurveCardTitle(text: "Livrets", trailing: totalEpargne.wholeEuros, isMasked: maskAmounts)
                    ForEach(savingsAccounts) { account in
                        NavigationLink {
                            AccountTransactionsView(account: account)
                                .toolbarVisibility(.visible, for: .navigationBar)
                        } label: {
                            let balance = displayedBalance(for: account)
                            CurveRow(
                                title: BankLabel.pretty(account.name),
                                value: balance.currencyFormatted,
                                isMasked: maskAmounts,
                                share: total > 0 ? balance / total : nil,
                                barColor: CurveTone.wealth(ThemeStore.current).fill
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if !investments.isEmpty {
                CurveCard {
                    CurveCardTitle(text: "Bourse", trailing: totalFinary.wholeEuros, isMasked: maskAmounts)
                    ForEach(investments) { CurvePlacementRow(account: $0, total: total) }
                }
            }
        }
    }

    // MARK: - Affichage classique

    private var classicPage: some View {
        ScrollView {
            VStack(spacing: 16) {
                epargneTotalCard
                if let points = cachedEpargnePoints, points.count >= 2 {
                    epargneChartSection(points: points)
                } else if cachedEpargnePoints == nil, totalEpargneDisplay > 0 {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                }

                NavigationLink {
                    SavingsGoalsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "target")
                            .foregroundStyle(AppDesign.settingsTeal)
                        Text("Objectifs d'épargne")
                            .foregroundStyle(AppDesign.titleColor)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                    }
                    .font(.subheadline)
                    .padding(AppDesign.cardPadding)
                    .contentShape(Rectangle())
                    .appCard()
                }
                .buttonStyle(.plain)

                if !savingsAccounts.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Livrets")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppDesign.titleColor)

                        LazyVStack(spacing: 12) {
                            ForEach(savingsAccounts) { account in
                                NavigationLink {
                                    AccountTransactionsView(account: account)
                                } label: {
                                    savingsAccountCard(account: account)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                let investmentAccounts = finaryAccounts.filter { !$0.isHidden && $0.isInvestment }
                if !investmentAccounts.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Bourse")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppDesign.titleColor)

                        LazyVStack(spacing: 12) {
                            ForEach(investmentAccounts) { account in
                                finarySavingsCard(account: account)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Mon épargne")
        .appPageHeader()
    }

    private var epargneTotalCard: some View {
        let showingSelectedPoint = selectedEpargneChartPoint != nil
        let points = cachedEpargnePoints ?? []
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                Spacer()
                Text("PATRIMOINE ÉPARGNE")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .tracking(AppTypography.metricLabelTracking)
                Spacer()
            }
            Text((showingSelectedPoint ? (selectedEpargneChartPoint?.value ?? totalEpargneDisplay) : totalEpargneDisplay).currencyFormatted)
                .font(AppTypography.fontAmountLarge)
                .foregroundStyle(.white)
                .blur(radius: maskAmounts ? 6 : 0)
                .frame(maxWidth: .infinity)
            Group {
                if showingSelectedPoint, let chartPoint = selectedEpargneChartPoint {
                    let variation = totalEpargneDisplay - chartPoint.value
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
                        .foregroundStyle(.white)
                        Text(chartPoint.date, format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                            .font(.caption)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                    }
                } else if let evo = epargnePeriodEvolution(from: points) {
                    VStack(alignment: .center, spacing: 2) {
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
                        .foregroundStyle(.white)
                        Text(epargnePerformanceLabel)
                            .font(.caption2)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                    }
                }
            }
            .frame(height: 44)
            .frame(maxWidth: .infinity, alignment: .center)
            if (cachedEpargnePoints?.count ?? 0) >= 2 {
                HStack(spacing: 6) {
                    ForEach(epargnePeriods, id: \.value) { p in
                        Button {
                            selectedEpargnePeriod = p.value
                        } label: {
                            Text(p.label)
                                .font(.caption)
                                .fontWeight(selectedEpargnePeriod == p.value ? .semibold : .regular)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(selectedEpargnePeriod == p.value ? AppDesign.accent : AppDesign.onAccentSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(selectedEpargnePeriod == p.value ? Color.white : Color.white.opacity(0.15))
                        .clipShape(Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // Footer (pour la taille constante avec la bourse)
            ZStack(alignment: .leading) {
                // Espace vide
            }
            .frame(height: 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .padding(AppDesign.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .fill(AppDesign.accentGradient)
        )
        .cardShadow()
    }

    private func epargneChartSection(points: [EpargnePoint]) -> some View {
        EvolutionChartView(
            points: points.map { EvolutionChartPoint(date: $0.date, value: $0.value) },
            selectedPoint: $selectedEpargneChartPoint,
            showXAxis: true,
            height: 200,
            useCardStyle: true,
            referenceTotal: totalEpargneDisplay,
            showRangeCaption: true
        )
    }

    private func saveEpargneSnapshotIfNeeded() {
        guard totalEpargneDisplay > 0 else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var descriptor = FetchDescriptor<EpargneSnapshot>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 5
        let recent = (try? modelContext.fetch(descriptor)) ?? []
        let alreadySaved = recent.contains { cal.isDate($0.date, inSameDayAs: today) }
        guard !alreadySaved else { return }
        modelContext.insert(EpargneSnapshot(date: today, total: totalEpargneDisplay))
        modelContext.safeSave()
    }

    private var allocationBarView: some View {
        let palette: [Color] = [Color.white.opacity(0.9), Color.white.opacity(0.75), Color.white.opacity(0.6), Color.white.opacity(0.5)]
        
        // Groupement par type/compte
        var groups: [(label: String, amount: Double)] = []
        for acc in savingsAccounts where !acc.isHidden {
            groups.append((acc.name, acc.balance))
        }
        for f in finaryAccounts where !f.isHidden && f.isSavings {
            groups.append((f.name, f.balance))
        }
        
        let total = groups.reduce(0) { $0 + $1.amount }
        let sorted = Array(groups.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }.prefix(4))
        
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(0..<sorted.count, id: \.self) { index in
                        let item = sorted[index]
                        let frac = total > 0 ? item.amount / total : 0
                        let width = max(geo.size.width * frac, frac > 0 ? 4 : 0)
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(palette[index % palette.count])
                            .frame(width: width)
                    }
                }
            }
            .frame(height: 6)
            
            HStack(spacing: 8) {
                ForEach(0..<sorted.count, id: \.self) { index in
                    let item = sorted[index]
                    let pct = total > 0 ? (item.amount / total * 100) : 0
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(palette[index % palette.count])
                            .frame(width: 6, height: 6)
                        Text("\(item.label) \(Int(round(pct))) %")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

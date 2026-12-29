import SwiftUI
import SwiftData
import Charts

/// Onglet Bourse : comptes Finary (PEA, CTO, PEE…).
struct PortfolioView: View {
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var finaryAccounts: [FinaryAccount]
    @Query(sort: \PortfolioSnapshot.date, order: .forward) private var snapshots: [PortfolioSnapshot]
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    @State private var vm = PortfolioViewModel()

    // Caches dérivés (évite de recalculer les computed properties à chaque render)
    @State private var cachedVisibleFinaryAccounts: [FinaryAccount] = []
    @State private var cachedFinaryTotal: Double = 0
    @State private var cachedChartPoints: [PortfolioViewModel.PortfolioPoint] = []
    @State private var cachedLocalPeriodEvolution: Double?
    @State private var cachedVisiblePeriods: [(label: String, value: String)] = []

    private var hasSomethingToShow: Bool {
        #if targetEnvironment(simulator)
        return !cachedVisibleFinaryAccounts.isEmpty || !snapshots.isEmpty
        #else
        return !cachedVisibleFinaryAccounts.isEmpty
        #endif
    }

    private var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    private func refreshPortfolioCaches() {
        cachedVisibleFinaryAccounts = finaryAccounts.filter { !$0.isHidden && $0.isInvestment }
        let accountsTotal = cachedVisibleFinaryAccounts.reduce(0) { $0 + $1.balance }
        #if targetEnvironment(simulator)
        if accountsTotal == 0, let last = snapshots.last {
            cachedFinaryTotal = last.total
        } else {
            cachedFinaryTotal = accountsTotal
        }
        #else
        cachedFinaryTotal = accountsTotal
        #endif
        cachedChartPoints = vm.chartPoints(snapshots: snapshots)
        cachedLocalPeriodEvolution = vm.localPeriodEvolution(snapshots: snapshots, finaryTotal: cachedFinaryTotal)
        cachedVisiblePeriods = vm.visiblePeriods(snapshots: snapshots, finaryTotal: cachedFinaryTotal)
        recomputeAllocationCache()
    }

    var body: some View {
        NavigationStack {
            Group {
                if !FinaryAPIService.hasStoredToken && !isSimulator {
                    connectPrompt
                } else if let err = vm.errorMessage {
                    errorView(err)
                } else if !hasSomethingToShow && !vm.isFinaryLoading {
                    emptyView
                } else if vm.isFinaryLoading && cachedVisibleFinaryAccounts.isEmpty {
                    portfolioSkeleton
                } else {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            totalCard
                            if cachedChartPoints.count >= 2 {
                                portfolioChart
                            }
                            if !cachedVisibleFinaryAccounts.isEmpty {
                                finarySection
                            }
                        }
                        .padding(.horizontal, AppDesign.horizontalPadding)
                        .padding(.top, 12)
                        .padding(.bottom, 40)
                    }
                    .scrollIndicators(.hidden)
                    .refreshable {
                        await vm.refreshAll(accounts: accounts, snapshots: snapshots)
                        refreshPortfolioCaches()
                    }
                }
            }
            .background(AppDesign.background)
            .navigationTitle("Bourse")
            .appPageHeader()
            .onAppear {
                vm.modelContext = modelContext
                vm.showKnownPositions(accounts: finaryAccounts.filter { !$0.isHidden && $0.isInvestment }, profileId: ProfileStore.shared.activeProfile.id)
                refreshPortfolioCaches()
                // À chaque retour sur l'onglet (throttle 5 min), pas seulement au premier affichage.
                guard vm.shouldAutoRefresh else { return }
                Task {
                    await vm.refreshAll(accounts: accounts, snapshots: snapshots)
                    refreshPortfolioCaches()
                }
            }
            .onChange(of: finaryAccounts.count) { refreshPortfolioCaches() }
            .onChange(of: snapshots.count) { refreshPortfolioCaches() }
            .onChange(of: vm.selectedPeriod) {
                cachedChartPoints = vm.chartPoints(snapshots: snapshots)
                cachedLocalPeriodEvolution = vm.localPeriodEvolution(snapshots: snapshots, finaryTotal: cachedFinaryTotal)
            }
            .onChange(of: vm.isFinaryLoading) { _, newValue in
                if !newValue {
                    refreshPortfolioCaches()
                    if vm.portfolioSummary == nil && FinaryAPIService.hasStoredToken && !vm.isSummaryLoading {
                        Task { await vm.loadPortfolioSummary() }
                    }
                }
            }
        }
    }

    // MARK: - Sections

    /// Carte principale : dégradé, valeur totale (Finary + manuels), évolution, période. Au touch sur le graphique, affiche le montant du point.
    private var totalCard: some View {
        let total = cachedFinaryTotal
        let showingSelectedPoint = vm.selectedChartPoint != nil
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                Spacer()
                Text("VALEUR TOTALE")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .tracking(AppTypography.metricLabelTracking)
                if vm.isFinaryLoading || vm.isSummaryLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white.opacity(0.9))
                        .scaleEffect(0.7)
                }
                Spacer()
            }
            Text((vm.selectedChartPoint?.value ?? total).currencyFormatted)
                .font(AppTypography.fontAmountLarge)
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .animation(AppMotion.cardSpring, value: total)
                .blur(radius: maskAmounts ? 6 : 0)
                .frame(maxWidth: .infinity)
            Group {
                if let point = vm.selectedChartPoint {
                    let variation = total - point.value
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
                        Text(point.date, format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
                            .font(.caption)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    evolutionBadgeWhite
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .frame(height: 44)
            HStack(spacing: 6) {
                ForEach(cachedVisiblePeriods, id: \.value) { p in
                    Button {
                        if vm.selectedPeriod != p.value {
                            HapticService.mediumTap()
                            vm.selectedPeriod = p.value
                            Task { await vm.loadPortfolioSummary() }
                        }
                    } label: {
                        Text(p.label)
                            .font(.caption)
                            .fontWeight(vm.selectedPeriod == p.value ? .semibold : .regular)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(vm.selectedPeriod == p.value ? AppDesign.accent : AppDesign.onAccentSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(vm.selectedPeriod == p.value ? Color.white : Color.white.opacity(0.15))
                    .clipShape(Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            // Barre d'allocation par compte (poids dans le total).
            if cachedFinaryTotal > 0, !cachedVisibleFinaryAccounts.isEmpty {
                allocationBarView(total: cachedFinaryTotal)
            }
            // Hauteur fixe pour éviter que la carte change de hauteur au touch du graphique.
            ZStack(alignment: .leading) {
                if showingSelectedPoint {
                    Color.clear
                } else if let date = vm.lastRefreshDate {
                    Text("Mise à jour : \(date.shortTimeLabel)")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                }
            }
            .frame(height: vm.lastRefreshDate != nil ? 18 : 0)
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


    /// Graphique d’évolution du portefeuille, style Finary (ligne + area), temporalité visible.
    private var portfolioChart: some View {
        EvolutionChartView(
            points: cachedChartPoints.map { EvolutionChartPoint(date: $0.date, value: $0.value) },
            selectedPoint: $vm.selectedChartPoint,
            showXAxis: true,
            height: 200,
            useCardStyle: true,
            referenceTotal: cachedFinaryTotal,
            showRangeCaption: true
        )
    }

    @State private var cachedAllocationGroups: [(label: String, pct: Double, colorIndex: Int)] = []

    private func recomputeAllocationCache() {
        let total = cachedFinaryTotal
        let palette = [0, 1, 2, 3]
        var dict: [String: (pct: Double, colorIndex: Int)] = [:]
        for (index, account) in cachedVisibleFinaryAccounts.enumerated() {
            let label = vm.allocationLabel(for: account)
            let pct = total > 0 ? (account.balance / total) * 100 : 0
            if let existing = dict[label] {
                dict[label] = (existing.pct + pct, existing.colorIndex)
            } else {
                dict[label] = (pct, index % palette.count)
            }
        }
        cachedAllocationGroups = dict.map { (label: $0.key, pct: $0.value.pct, colorIndex: $0.value.colorIndex) }
            .filter { $0.pct > 0 }
            .sorted { $0.pct > $1.pct }
    }

    private func allocationBarView(total: Double) -> some View {
        let palette: [Color] = [Color.white.opacity(0.9), Color.white.opacity(0.75), Color.white.opacity(0.6), Color.white.opacity(0.5)]
        let grouped = cachedAllocationGroups
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(grouped.enumerated()), id: \.offset) { _, item in
                        let frac = item.pct / 100.0
                        let width = max(geo.size.width * frac, frac > 0 ? 4 : 0)
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(palette[item.colorIndex])
                            .frame(width: width)
                    }
                }
            }
            .frame(height: 6)
            HStack(spacing: 8) {
                ForEach(Array(grouped.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                            .fill(palette[item.colorIndex])
                            .frame(width: 6, height: 6)
                        Text("\(item.label) \(Int(round(item.pct))) %")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                    }
                }
            }
        }
    }

    /// Évolution sur la période, style texte clair pour carte dégradée.
    @ViewBuilder
    private var evolutionBadgeWhite: some View {
        let evo: Double? = {
            switch vm.selectedPeriod {
            case "1d", "1w":
                return cachedLocalPeriodEvolution ?? vm.portfolioSummary?.investmentPeriodEvolution ?? vm.portfolioSummary?.periodEvolution
            default:
                return cachedLocalPeriodEvolution
            }
        }()
        if vm.isSummaryLoading {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white.opacity(0.8))
                .scaleEffect(0.7)
        } else if let evo {
            let currentBase = cachedFinaryTotal - evo
            let pct: Double? = currentBase > 0 ? evo / currentBase * 100 : nil
            VStack(alignment: .center, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: evo >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.caption2)
                    Text("\(evo >= 0 ? "+" : "")\(evo.currencyFormatted)")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    if let pct {
                        Text("(\(pct >= 0 ? "+" : "")\(String(format: "%.1f", pct))%)")
                            .font(.caption)
                    }
                }
                .foregroundStyle(evo >= 0 ? Color.white.opacity(0.95) : Color.white.opacity(0.9))
                .blur(radius: maskAmounts ? 6 : 0)
                Text(vm.portfolioPerformanceLabel)
                    .font(.caption2)
                    .foregroundStyle(AppDesign.onAccentSecondary)
            }
        } else if ["1m", "3m", "1y"].contains(vm.selectedPeriod) {
            Text("En accumulation…")
                .font(.caption)
                .foregroundStyle(AppDesign.onAccentSecondary)
        }
    }

    private var finarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Placements")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                Spacer()
                if vm.isFinaryLoading {
                    ProgressView().scaleEffect(0.7)
                }
            }

            LazyVStack(spacing: 12) {
                ForEach(Array(cachedVisibleFinaryAccounts.enumerated()), id: \.element.id) { index, account in
                    let positions = vm.finaryPositions[account.id] ?? []
                    let pnl = account.upnl ?? (positions.isEmpty ? nil : positions.reduce(0) { $0 + $1.unrealizedPnl })
                    NavigationLink {
                        FinaryAccountDetailView(account: account, positions: positions, quantitiesSince: vm.quantitiesSince[account.id])
                    } label: {
                        accountCard(
                            account: account,
                            subtitle: vm.isFinaryLoading
                                ? "Chargement…"
                                : positions.isEmpty
                                    ? (account.displaySubtitle ?? account.accountType ?? "PEA")
                                    : "\(positions.count) position(s)",
                            totalPortfolio: cachedFinaryTotal,
                            pnl: pnl
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Carte compte Bourse : gauche = Icône + Nom/Sous-titre, droite = bloc données (Valeur, Daily, Total). Effet au touch sur Total.
    @ViewBuilder
    private func accountCard(account: FinaryAccount, subtitle: String, totalPortfolio: Double, pnl: Double?) -> some View {
        let weightPct = totalPortfolio > 0 ? (account.balance / totalPortfolio) * 100 : 0
        let totalReturnPct: Double? = {
            guard let upnl = pnl else { return nil }
            let cost = account.balance - upnl
            guard cost > 0 else { return nil }
            return (upnl / cost) * 100
        }()
        AccountCardContent(
            account: account,
            subtitle: subtitle,
            totalPortfolio: totalPortfolio,
            pnl: pnl,
            totalReturnPct: totalReturnPct,
            weightPct: weightPct,
            maskAmounts: maskAmounts
        )
    }

    // MARK: - Carte compte Bourse (contenu avec bloc données 3 niveaux + effet touch)
    private struct AccountCardContent: View {
    let account: FinaryAccount
    let subtitle: String
    let totalPortfolio: Double
    let pnl: Double?
    let totalReturnPct: Double?
    let weightPct: Double
    let maskAmounts: Bool

    private var dailyLine: String? {
        guard let pnl = pnl, let pct = totalReturnPct else { return nil }
        let sign = pnl >= 0 ? "↑" : "↓"
        return "\(sign) \(pnl >= 0 ? "+" : "")\(pnl.currencyFormatted) (\(pct >= 0 ? "+" : "")\(String(format: "%.1f", pct))%)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                // Left: Icon + Asset name / subtext
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(AppDesign.accent.opacity(0.15))
                            .frame(width: 40, height: 40)
                        Image(systemName: iconName)
                            .font(.system(size: AppTypography.iconSizeMedium, weight: .medium))
                            .foregroundStyle(AppDesign.accent)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(AppDesign.titleColor)
                            .lineLimit(2)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
                Spacer(minLength: 8)
                // Right: Data block (3 levels, right-aligned)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(account.balance.currencyFormatted)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                        .contentTransition(.numericText())
                        .animation(AppMotion.cardSpring, value: account.balance)
                        .blur(radius: maskAmounts ? 6 : 0)
                    if let line = dailyLine {
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(pnl ?? 0 >= 0 ? AppDesign.accent : AppDesign.brickRed)
                            .blur(radius: maskAmounts ? 6 : 0)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
            }
            if totalPortfolio > 0, weightPct >= 0.5 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Poids \(Int(round(weightPct))) %")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(AppDesign.captionColor.opacity(0.15))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(AppDesign.accent)
                                .frame(width: max(0, geo.size.width * (weightPct / 100)), height: 6)
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
        .padding(16)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .stroke(AppDesign.captionColor.opacity(0.12), lineWidth: 1)
        )
    }

    private var iconName: String {
        let t = (account.accountType ?? "").lowercased()
        if t.contains("pea") { return "chart.line.uptrend.xyaxis" }
        if t.contains("pee") || t.contains("per") { return "briefcase.fill" }
        return "banknote.fill"
    }
    }

    // MARK: - États vides / erreur

    private var portfolioSkeleton: some View {
        ScrollView {
            VStack(spacing: 16) {
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(AppDesign.accentGradient)
                    .frame(height: 200)
                    .overlay {
                        VStack(spacing: 12) {
                            Text("VALEUR TOTALE")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(AppDesign.onAccentSecondary)
                                .tracking(AppTypography.metricLabelTracking)
                            RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                                .fill(Color.white.opacity(0.3))
                                .frame(width: 140, height: 42)
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(Color.white.opacity(0.2))
                                .frame(width: 100, height: 10)
                        }
                    }

                VStack(alignment: .leading, spacing: 0) {
                    Capsule()
                        .fill(AppDesign.captionColor.opacity(0.2))
                        .frame(width: 120, height: 14)
                        .padding(.bottom, 12)
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(AppDesign.captionColor.opacity(0.15))
                                .frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Capsule().fill(AppDesign.captionColor.opacity(0.2)).frame(width: 100, height: 12)
                                Capsule().fill(AppDesign.captionColor.opacity(0.15)).frame(width: 60, height: 10)
                            }
                            Spacer()
                            Capsule().fill(AppDesign.captionColor.opacity(0.2)).frame(width: 70, height: 14)
                        }
                        .padding(.vertical, 12)
                        if index < 2 { Divider().padding(.leading, 0) }
                    }
                }
                .padding(AppDesign.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppDesign.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
                .cardShadow()
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
    }

    private var connectPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: AppTypography.emptyStateIconSize))
                .foregroundStyle(AppDesign.captionColor)
            Text("Connectez vos comptes bourse")
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
            Text("Paramètres → Finary pour connecter vos comptes (PEA, CTO, PEE…).")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AppDesign.horizontalPadding)
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: AppTypography.emptyStateIconSize))
                .foregroundStyle(AppDesign.brickRed)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(AppDesign.bodyColor)
                .multilineTextAlignment(.center)
            Button("Réessayer") {
                HapticService.mediumTap()
                Task {
                    await vm.refreshAll(accounts: accounts, snapshots: snapshots)
                    refreshPortfolioCaches()
                }
            }
            .tint(AppDesign.accent)
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AppDesign.horizontalPadding)
    }

    private var emptyView: some View {
        VStack(spacing: 16) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: AppTypography.emptyStateIconSize))
                .foregroundStyle(AppDesign.captionColor)
            Text("Aucun compte d'investissement")
                .font(.headline)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
            Text("Connecte Finary ou ajoute un compte manuel pour commencer")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(AppDesign.horizontalPadding)
    }

}

// MARK: - Détail compte Finary (positions)

struct FinaryAccountDetailView: View {
    let account: FinaryAccount
    let positions: [FinaryPosition]
    var quantitiesSince: Date?
    @Environment(ProfilePreferences.self) private var prefs
    @Environment(\.curveTone) private var inheritedTone
    private var maskAmounts: Bool { prefs.maskAmounts }

    /// PnL : priorité à l'upnl API (plus fiable), sinon somme des positions
    private var displayUpnl: Double? {
        account.upnl ?? (positions.isEmpty ? nil : positions.reduce(0) { $0 + $1.unrealizedPnl })
    }

    private var upnlPercent: Double? {
        guard let upnl = displayUpnl,
              let bv = account.buyingValue ?? (positions.isEmpty ? nil : positions.reduce(0) { $0 + $1.costBasis }),
              bv > 0 else { return nil }
        return upnl / bv * 100
    }

    /// « 28 déc. », ou le nombre de lignes suivies si certaines n'ont pas de cours public.
    private var quoteLabel: String {
        let dates = positions.compactMap(\.quotedAt)
        guard let latest = dates.max() else { return "Ceux de Finary" }
        let day = CurveDates.dayShort(latest)
        return dates.count == positions.count ? day : "\(day) (\(dates.count) lignes sur \(positions.count))"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(AppDesign.captionColor)
            Spacer()
            Text(value).foregroundStyle(AppDesign.bodyColor)
        }
    }

    var body: some View {
        if CurveDesign.isActive { curvePage } else { classicPage }
    }

    // MARK: Affichage en courbe

    private var curvePage: some View {
        CurvePage(
            title: account.name,
            tone: inheritedTone ?? .wealth(ThemeStore.current),
            reading: CurveReading(label: "Valeur", value: account.balance.currencyFormatted, figures: figures),
            // Simple vague : l'historique d'un compte seul n'est pas enregistré.
            values: [0.5, 0.95, 0.75, 0.2, 0.35, 0.05],
            isMasked: maskAmounts
        ) {
            CurveCard {
                CurveCardTitle(text: "Lignes", trailing: positions.isEmpty ? nil : "\(positions.count)")
                if positions.isEmpty {
                    Text("Aucune ligne connue pour ce compte.")
                        .font(.subheadline)
                        .foregroundStyle(CurvePalette.dim)
                        .padding(.vertical, 8)
                }
                ForEach(positions.sorted { $0.valuation > $1.valuation }) { positionRow($0) }
            }
            CurveCard {
                CurveCardTitle(text: "Détails")
                if let buyingValue = account.buyingValue {
                    CurveRow(title: "Valeur d’achat", value: buyingValue.currencyFormatted, isMasked: maskAmounts)
                }
                if let bank = account.bankName, !bank.isEmpty {
                    CurveRow(title: "Établissement", value: bank)
                }
                if !positions.isEmpty {
                    CurveRow(title: "Cours", value: quoteLabel)
                    if let quantitiesSince {
                        CurveRow(title: "Quantités inchangées", value: "depuis le \(CurveDates.dayShort(quantitiesSince))")
                    }
                }
            }
        }
    }

    private var figures: [CurveFigure] {
        guard let gain = displayUpnl else { return [] }
        return [CurveFigure(label: gain < 0 ? "Perte" : "Gain", value: CurveChange.amount(gain))]
            + (upnlPercent.map { [CurveFigure(label: "Soit", value: CurveChange.percent($0 / 100))] } ?? [])
    }

    private func positionRow(_ position: FinaryPosition) -> some View {
        let quantity = position.quantity.formatted(.number.precision(.fractionLength(0...4)).locale(Locale(identifier: "fr_FR")))
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(position.securityName)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                Group {
                    Text("\(quantity) × \(position.currentPrice.currencyFormatted)")
                    Text("Acheté \(position.buyingPrice.currencyFormatted)")
                }
                .font(.footnote)
                .foregroundStyle(CurvePalette.dim)
                .blur(radius: maskAmounts ? 6 : 0)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(position.valuation.currencyFormatted)
                    .font(.body.weight(.medium))
                    .blur(radius: maskAmounts ? 8 : 0)
                Text(CurveChange.percent(position.unrealizedPnlRate))
                    .font(.footnote)
                    .foregroundStyle(position.unrealizedPnl < 0 ? CurvePalette.problem : CurvePalette.plus)
            }
            .fixedSize()
        }
        .monospacedDigit()
        .foregroundStyle(CurvePalette.ink)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let isin = position.isin, !isin.isEmpty {
                Button("Copier le code \(isin)", systemImage: "doc.on.doc") { UIPasteboard.general.string = isin }
            }
        }
    }

    // MARK: Affichage classique

    private var classicPage: some View {
        List {
            Section {
                HStack {
                    Text("Valorisation")
                        .foregroundStyle(AppDesign.captionColor)
                    Spacer()
                    Text(account.balance.currencyFormatted)
                        .font(.headline)
                        .fontWeight(.bold)
                        .foregroundStyle(AppDesign.titleColor)
                        .blur(radius: maskAmounts ? 6 : 0)
                }
                if let upnl = displayUpnl {
                    HStack {
                        Text("+ / - value latente")
                            .foregroundStyle(AppDesign.captionColor)
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(upnl >= 0 ? "+" : "")\(upnl.currencyFormatted)")
                                .foregroundStyle(upnl >= 0 ? AppDesign.accent : AppDesign.brickRed)
                                .blur(radius: maskAmounts ? 6 : 0)
                            if let pct = upnlPercent {
                                Text("\(pct >= 0 ? "+" : "")\(String(format: "%.2f", pct))%")
                                    .font(.caption)
                                    .foregroundStyle(pct >= 0 ? AppDesign.accent : AppDesign.brickRed)
                                    .blur(radius: maskAmounts ? 6 : 0)
                            }
                        }
                    }
                }
                if let bv = account.buyingValue {
                    HStack {
                        Text("Valeur d'achat")
                            .foregroundStyle(AppDesign.captionColor)
                        Spacer()
                        Text(bv.currencyFormatted)
                            .foregroundStyle(AppDesign.titleColor)
                            .blur(radius: maskAmounts ? 6 : 0)
                    }
                }
                if let bank = account.bankName, !bank.isEmpty {
                    HStack {
                        Text("Établissement")
                            .foregroundStyle(AppDesign.captionColor)
                        Spacer()
                        Text(bank)
                            .foregroundStyle(AppDesign.bodyColor)
                    }
                }
                if !positions.isEmpty {
                    infoRow("Cours", quoteLabel)
                    if let quantitiesSince {
                        infoRow("Quantités inchangées depuis", CurveDates.dayShort(quantitiesSince))
                    }
                }
            }
            .appRowBackground()

            Section {
                if positions.isEmpty {
                    Text("Aucune position disponible.")
                        .font(.subheadline)
                        .foregroundStyle(AppDesign.captionColor)
                } else {
                    ForEach(positions) { pos in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pos.securityName)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                        .foregroundStyle(AppDesign.titleColor)
                                    HStack(spacing: 6) {
                                        if let sym = pos.symbol, !sym.isEmpty {
                                            Text(sym)
                                                .font(.caption)
                                                .foregroundStyle(AppDesign.captionColor)
                                        }
                                        if let isin = pos.isin, !isin.isEmpty {
                                            Text(isin)
                                                .font(.caption2)
                                                .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                                        }
                                    }
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(pos.valuation.currencyFormatted)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(AppDesign.titleColor)
                                        .blur(radius: maskAmounts ? 6 : 0)
                                    let pct = pos.unrealizedPnlRate * 100
                                    Text("\(pct >= 0 ? "+" : "")\(String(format: "%.1f", pct))%")
                                        .font(.caption)
                                        .foregroundStyle(pos.unrealizedPnl >= 0 ? AppDesign.accent : AppDesign.brickRed)
                                        .blur(radius: maskAmounts ? 6 : 0)
                                }
                            }
                            HStack {
                                Text("\(pos.quantity.formatted(.number.precision(.fractionLength(0...4)))) × \(pos.currentPrice.currencyFormatted)")
                                    .font(.caption2)
                                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                                    .blur(radius: maskAmounts ? 6 : 0)
                                Spacer()
                                Text("PRU \(pos.buyingPrice.currencyFormatted)")
                                    .font(.caption2)
                                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                                    .blur(radius: maskAmounts ? 6 : 0)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } header: {
                Text("Positions")
                    .foregroundStyle(AppDesign.captionColor)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .textCase(.uppercase)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("")
        .appPageHeader()
        .toolbar {
            AppToolbarItem(placement: .principal) {
                Text(account.name)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(CurveDesign.isActive ? .white : AppDesign.titleColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

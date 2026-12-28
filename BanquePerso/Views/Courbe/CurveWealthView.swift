import SwiftUI
import SwiftData

/// Écran « Patrimoine » : comptes, bourse et objectifs. La courbe suit l'épargne et la bourse jour après jour.
struct CurveWealthView: View {
    let profile: UserProfile

    @Query(sort: \EpargneSnapshot.date) private var snapshots: [EpargneSnapshot]
    @Query(sort: \PortfolioSnapshot.date) private var portfolioSnapshots: [PortfolioSnapshot]
    @Query private var finaryAccounts: [FinaryAccount]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @State private var portfolio = PortfolioViewModel()
    @State private var chosenDate: Date?
    @State private var showPortfolio = false
    @State private var accountToRename: Account?
    /// Quatre derniers chiffres de l'IBAN, par identifiant de compte bancaire.
    @State private var accountEndings: [String: String] = [:]
    /// Finary vient d'être ouvert pour resynchroniser : relire au retour dans l'app.
    @State private var isAwaitingFinary = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfilePreferences.self) private var prefs
    @Environment(ProfileManager.self) private var profileManager

    private struct Point {
        let date: Date
        let total: Double
    }

    private var dashboard: DashboardViewModel { DashboardViewModel.retainedViewModel(forProfileId: profile.id) }
    private var isMasked: Bool { prefs.maskAmounts }
    private var theme: AccentTheme { ProfilePreferences.readAccentTheme(for: profile.id) }

    private var investments: [FinaryAccount] {
        guard profile.showBourse else { return [] }
        return finaryAccounts.filter { !$0.isHidden && $0.isInvestment }.sorted { $0.balance > $1.balance }
    }
    private var savings: [Account] { profile.showEpargne ? dashboard.savingsAccounts : [] }
    private var inBank: Double { dashboard.displayBalance }
    private var savingsTotal: Double { profile.showEpargne ? dashboard.totalEpargne : 0 }
    private var marketTotal: Double { investments.reduce(0) { $0 + $1.balance } }

    /// Historique enregistré chaque jour ; le dernier point est toujours la valeur actuelle.
    private var points: [Point] {
        let today = Calendar.current.startOfDay(for: Date())
        let current = savingsTotal + marketTotal
        let history = snapshots.map { Point(date: $0.date, total: $0.total) }
        return Self.tidy(history.filter { $0.date < today }.suffix(365) + [Point(date: today, total: current)])
    }

    /// Retire les premiers jours où une partie du patrimoine n'était pas encore suivie (la courbe partait de presque rien),
    /// et espace les points : une valeur par jour sur un an donne une courbe dentelée.
    private static func tidy(_ points: [Point]) -> [Point] {
        let middle = points.map(\.total).sorted()[points.count / 2]
        let start = points.prefix(points.count / 4).lastIndex { $0.total < middle / 2 }.map { $0 + 1 } ?? 0
        let kept = Array(points[start...])
        let step = max(1, kept.count / 48)
        return kept.enumerated().filter { (kept.count - 1 - $0.offset) % step == 0 }.map(\.element)
    }

    var body: some View {
        let points = self.points
        let selected = chosenDate.flatMap { date in points.firstIndex { $0.date == date } }
        CurveScreen(
            tab: CurveTab.wealth,
            tone: .wealth(theme),
            reading: reading(points, selected: selected),
            trace: CurveTrace(
                values: points.count > 1 ? points.map(\.total) : [points[0].total, points[0].total],
                isSoftened: true,
                selected: points.count > 1 ? selected ?? points.count - 1 : 1,
                home: points.count > 1 ? points.count - 1 : nil,
                axis: points.count > 1 ? [
                    CurveAxisLabel(index: 0, text: CurveDates.dayShort(points[0].date)),
                    CurveAxisLabel(index: points.count - 1, text: "Aujourd’hui")
                ] : []
            ),
            isMasked: isMasked,
            isBusy: portfolio.isFinaryLoading,
            onSelect: { index in
                guard points.indices.contains(index) else { return }
                chosenDate = index == points.count - 1 ? nil : points[index].date
            },
            onReset: chosenDate == nil ? nil : { chosenDate = nil },
            onRefresh: hasMarket ? { await refreshMarket() } : nil
        ) {
            accountsCard
            ForEach(goals.filter { !$0.isCompleted }) { goalCard($0) }
            manageCard
        }
        .sheet(isPresented: $showPortfolio) {
            PortfolioView()
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $accountToRename) { account in
            NavigationStack { AccountEditView(account: account) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, isAwaitingFinary else { return }
            isAwaitingFinary = false
            Task { await refreshMarket() }
        }
        .onAppear { DashboardViewModel.loadIfNeeded(for: profile, profileManager: profileManager) }
        .task {
            accountEndings = EnableBankingService.loadCachedAccounts(profileId: profile.id.uuidString)
                .reduce(into: [:]) { endings, account in
                    if let iban = account.iban, iban.count > 8 { endings[account.uid] = String(iban.suffix(4)) }
                }
            portfolio.modelContext = modelContext
            if hasMarket { portfolio.showKnownPositions(accounts: investments, profileId: profile.id) }
            guard hasMarket, portfolio.shouldAutoRefresh else { return }
            await refreshMarket()
        }
    }

    private var hasMarket: Bool { profile.showBourse && FinaryAPIService.hasStoredToken }

    private func refreshMarket() async {
        portfolio.modelContext = modelContext
        await portfolio.refreshAll(accounts: accounts, snapshots: portfolioSnapshots)
    }

    // MARK: - En-tête

    private func reading(_ points: [Point], selected: Int?) -> CurveReading {
        if let selected {
            let point = points[selected]
            let change = points[points.count - 1].total - point.total
            return CurveReading(
                label: "Épargne et bourse, le \(CurveDates.short(point.date))",
                value: point.total.wholeEuros,
                caption: "\(change >= 0 ? "+" : "")\(change.wholeEuros) depuis"
            )
        }
        let change = points[points.count - 1].total - points[0].total
        return CurveReading(
            label: "Tout ce que tu as",
            value: (inBank + savingsTotal + marketTotal).currencyFormatted,
            caption: points.count > 1 ? "Épargne et bourse : \(change >= 0 ? "+" : "")\(change.wholeEuros)" : ""
        )
    }

    // MARK: - Cartes

    private static let bankColor = ThemePalette.adaptive(light: 0x4D76AB, dark: 0x7FA3D1)
    private static let savingsColor = ThemePalette.adaptive(light: 0x1F7A55, dark: 0x62BE95)
    private static let marketColor = ThemePalette.adaptive(light: 0x454BA8, dark: 0x8F94E3)

    /// Tous les comptes dans une seule carte, par famille.
    private var accountsCard: some View {
        let parts: [(Double, Color)] = [(inBank, Self.bankColor), (savingsTotal, Self.savingsColor), (marketTotal, Self.marketColor)]
        let total: Double = max(1, parts.reduce(0.0) { $0 + max(0, $1.0) })
        let shares: [(Double, Color)] = parts.filter { $0.0 > 0 }.map { ($0.0 / total, $0.1) }
        return CurveCard {
            CurveShareBar(parts: shares)
                .padding(.vertical, 6)
            groupTitle("En banque", inBank, color: Self.bankColor)
            ForEach(Array(dashboard.currentAccounts.enumerated()), id: \.element.id) { index, account in
                accountRow(account, balance: account.balance, position: index + 1)
            }
            if !savings.isEmpty {
                groupTitle("Épargne", savingsTotal, color: Self.savingsColor)
                ForEach(Array(savings.enumerated()), id: \.element.id) { index, account in
                    let isManual = (account.finaryAccountId ?? "").isEmpty && account.isSavings
                    accountRow(account, balance: isManual ? dashboard.manualLivretBalances[account.id] ?? account.balance : account.balance, position: index + 1)
                }
            }
            if !investments.isEmpty {
                groupTitle("Bourse", marketTotal, color: Self.marketColor)
                ForEach(investments) { marketRow($0) }
            }
            if let error = portfolio.errorMessage {
                Text("Mise à jour de la bourse impossible : \(error)")
                    .font(.footnote)
                    .foregroundStyle(AppDesign.orange)
                    .padding(.vertical, 6)
            }
        }
    }

    private func groupTitle(_ title: String, _ amount: Double, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Text(amount.wholeEuros)
                .monospacedDigit()
                .blur(radius: isMasked ? 6 : 0)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(CurvePalette.dim)
        .padding(.top, 10)
    }

    private func goalCard(_ goal: SavingsGoal) -> some View {
        NavigationLink {
            SavingsGoalsView().toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            CurveCard {
                CurveCardTitle(text: goal.name, trailing: "\(Int((goal.progress * 100).rounded())) %")
                CurveShareBar(parts: [(goal.progress, CurveTone.wealth(theme).fill)])
                    .padding(.vertical, 6)
                Text("Reste \(goal.remaining.wholeEuros) sur \(goal.targetAmount.wholeEuros)")
                    .font(.subheadline)
                    .foregroundStyle(CurvePalette.dim)
                    .blur(radius: isMasked ? 6 : 0)
            }
        }
        .buttonStyle(.plain)
    }

    private var manageCard: some View {
        CurveFold(title: "Détails et gestion") {
            if profile.showBourse {
                Button { showPortfolio = true } label: {
                    CurveRow(title: investments.isEmpty ? "Connecter la bourse" : "Performances de la bourse", showsChevron: true, icon: "chart.pie")
                }
                .buttonStyle(.plain)
                if hasMarket {
                    Button {
                        guard let url = URL(string: "https://app.finary.com") else { return }
                        isAwaitingFinary = true
                        openURL(url)
                    } label: {
                        CurveRow(title: "Resynchroniser dans Finary", showsChevron: true, icon: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.plain)
                }
            }
            if profile.showEpargne {
                link("Évolution de l’épargne", icon: "chart.xyaxis.line") { EpargneDetailView() }
            }
            link(goals.isEmpty ? "Créer un objectif" : "Objectifs et versements", icon: "target") { SavingsGoalsView() }
            link("Gérer les comptes", icon: "slider.horizontal.3") { AccountsSettingsView() }
        }
    }

    /// La banque nomme souvent tous les comptes d'après leur titulaire : les distinguer par leur numéro.
    private func accountTitle(_ account: Account, position: Int) -> String {
        let namesakes = (dashboard.currentAccounts + savings).filter { $0.name == account.name }
        guard namesakes.count > 1 else { return BankLabel.pretty(account.name) }
        if let ending = accountEndings[account.finaryAccountId ?? ""] { return "Compte •• \(ending)" }
        return "Compte \(position)"
    }

    private func accountRow(_ account: Account, balance: Double, position: Int) -> some View {
        NavigationLink {
            AccountTransactionsView(account: account)
                .toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            CurveRow(
                title: accountTitle(account, position: position),
                value: balance.currencyFormatted,
                valueColor: balance < 0 ? CurvePalette.problem : CurvePalette.ink,
                isMasked: isMasked
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Renommer", systemImage: "pencil") { accountToRename = account }
        }
    }

    private func marketRow(_ account: FinaryAccount) -> some View {
        NavigationLink {
            FinaryAccountDetailView(account: account, positions: portfolio.finaryPositions[account.id] ?? [], quantitiesSince: portfolio.quantitiesSince[account.id])
                .toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            let gain = account.upnl ?? 0
            CurveRow(
                title: account.name,
                detail: gain == 0 || isMasked ? nil : "\(gain > 0 ? "Gain" : "Perte") de \(abs(gain).wholeEuros)",
                value: account.balance.currencyFormatted,
                detailColor: gain < 0 ? CurvePalette.problem : CurvePalette.plus,
                isMasked: isMasked
            )
        }
        .buttonStyle(.plain)
    }

    private func link<Destination: View>(_ title: String, icon: String = "target", @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination().toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            CurveRow(title: title, showsChevron: true, icon: icon)
        }
        .buttonStyle(.plain)
    }
}

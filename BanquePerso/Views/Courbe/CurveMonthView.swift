import SwiftUI
import SwiftData

/// Écran « Mois » : la courbe du solde, du dernier salaire au prochain, ou d'un mois terminé. Hébergé par `DashboardView`,
/// qui garde la synchronisation et les données.
struct CurveMonthView<Notices: View>: View {
    let vm: DashboardViewModel
    let profile: UserProfile
    let theme: AccentTheme
    @Binding var transactionToEdit: Transaction?
    @Binding var showPeriodExpenses: Bool
    let onRefresh: () -> Void
    @ViewBuilder let notices: () -> Notices

    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]
    @State private var currentTimeline: BalanceTimeline?
    /// Mois affiché : 0 pour celui en cours, 1 pour le précédent… Le ViewModel de l'accueil, lui, reste sur le mois en cours.
    @State private var monthOffset = 0
    @State private var pastTimeline: BalanceTimeline?
    @State private var loadedOffset = 0
    @State private var showPastOperations = false
    @State private var alerts: [SmartAlert] = []
    @State private var showAlerts = false
    /// « À venir » : toutes les opérations plutôt que les premières.
    @State private var showsAllUpcoming = false
    /// Jour choisi sur la courbe (nil : aujourd'hui) ; ses opérations s'affichent en premier.
    @State private var chosenDay: Int?
    @State private var spending: Double = 0
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @Environment(NavigationState.self) private var navigationState
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs
    @Environment(CurveChrome.self) private var chrome

    private var showWhatIf: Bool { chrome.showWhatIf }
    private static var shortList: Int { 4 }

    /// En dessous de ce budget par jour, l'écran passe en jaune.
    private static var tightBudget: Double { 15 }

    private struct RefreshKey: Equatable {
        let isActive: Bool
        let isReady: Bool
        let transactions: Int
        let manualCharges: Int
        let loaded: Int
        let balance: Double
        let bankBalance: Double
        let lastSync: Date?
    }

    private struct PastKey: Equatable {
        let offset: Int
        let refresh: RefreshKey
    }

    /// Pendant le chargement d'un autre mois, le précédent reste affiché.
    private var timeline: BalanceTimeline? { monthOffset == 0 ? currentTimeline : pastTimeline ?? currentTimeline }
    private var isPast: Bool { timeline?.isPast == true }

    private var refreshKey: RefreshKey {
        RefreshKey(
            isActive: profileManager.activeProfile.id == profile.id,
            isReady: vm.dashboardContentVisible && vm.isCurrentPeriod,
            transactions: appEventBus.transactionsChangedToken,
            manualCharges: appEventBus.manualChargesChangedToken,
            loaded: vm.periodTransactions.count,
            balance: vm.projectedBalance,
            bankBalance: vm.displayBalance,
            lastSync: vm.lastSyncDate
        )
    }

    var body: some View {
        @Bindable var chrome = chrome
        CurveScreen(
            tab: CurveTab.month,
            tone: tone,
            reading: reading,
            trace: trace,
            isMasked: prefs.maskAmounts,
            isBusy: vm.shouldShowProjectedBalanceSkeleton || vm.isShowingBalanceSyncSpinner || !vm.dashboardContentVisible
                || monthOffset != loadedOffset,
            listKey: AnyHashable(monthOffset),
            onSelect: { day in
                chosenDay = day == timeline?.today ? nil : day
            },
            onReset: chosenDay == nil || showWhatIf ? nil : { chosenDay = nil },
            resetTitle: isPast ? "Tout le mois" : "Aujourd’hui",
            periods: showWhatIf ? nil : periods,
            needsWholeCurve: showWhatIf,
            onRefresh: {
                onRefresh()
                try? await Task.sleep(for: .milliseconds(600))
            }
        ) {
            list
        }
        .sheet(isPresented: $chrome.showWhatIf, onDismiss: { spending = 0 }) {
            WhatIfSheet(spending: $spending, maximum: max(300, abs(vm.projectedBalance)), verdict: verdict)
                .presentationDetents([.height(300)])
                .presentationBackgroundInteraction(.enabled)
                .presentationDragIndicator(.visible)
                .presentationBackground(CurvePalette.background)
        }
        .onChange(of: showWhatIf, initial: true) { _, isShown in
            guard isShown else { return }
            monthOffset = 0
            chosenDay = nil
        }
        .onAppear { if vm.selectedPeriodOffset != 0 { vm.selectedPeriodOffset = 0 } }
        .task(id: refreshKey) { await refresh() }
        .task(id: PastKey(offset: monthOffset, refresh: refreshKey)) { await loadPastMonth() }
        .navigationDestination(isPresented: $showPastOperations) {
            let shown = range(monthOffset)
            CurveOperationsView(
                title: "Opérations", when: "en \(monthName(shown.start))", scope: .all,
                start: shown.start, end: shown.end, tone: .month(theme)
            )
        }
        #if DEBUG
        // Captures d'écran automatiques : ouvrir un mois passé.
        .task {
            let wanted = UserDefaults.standard.integer(forKey: "courbeMois")
            guard wanted > 0 else { return }
            try? await Task.sleep(for: .seconds(3))
            monthOffset = min(wanted, monthCount - 1)
        }
        #endif
        .openForScreenshots { showPeriodExpenses = true }
    }

    // MARK: - Choix du mois

    private var monthCount: Int { vm.useSalaryDates ? max(1, min(36, vm.cachedSalaryDates.count)) : 24 }

    /// Mêmes périodes que l'accueil classique.
    private func range(_ offset: Int) -> (start: Date, end: Date) {
        let start = DashboardPeriodManager.selectedPeriodStart(
            useSalaryDates: vm.useSalaryDates, selectedPeriodOffset: offset,
            cachedSalaryDates: vm.cachedSalaryDates, salaryDay: vm.salaryDay
        )
        let end = DashboardPeriodManager.selectedPeriodEnd(
            useSalaryDates: vm.useSalaryDates, selectedPeriodOffset: offset, selectedPeriodStart: start,
            cachedSalaryDates: vm.cachedSalaryDates, salaryDay: vm.salaryDay
        )
        return (start, end)
    }

    private func monthName(_ start: Date) -> String {
        Calendar.current.isDate(start, equalTo: Date(), toGranularity: .year) ? CurveDates.month(start) : CurveDates.monthYear(start)
    }

    private var periods: CurvePeriods {
        CurvePeriods(
            titles: (0..<monthCount).map { monthName(range($0).start).capitalizedFirst },
            selected: monthOffset
        ) { offset in
            chosenDay = nil
            monthOffset = offset
        }
    }

    private func loadPastMonth() async {
        let offset = monthOffset
        guard offset > 0 else {
            pastTimeline = nil
            loadedOffset = 0
            return
        }
        guard refreshKey.isReady else { return }
        if loadedOffset == offset {
            // Même mois, données changées : regrouper les changements d'une même synchro.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        let wanted = range(offset)
        let loaded = await BalanceTimeline.loadPast(
            container: profileManager.containerFor(profile), start: wanted.start, end: wanted.end,
            currentBalance: vm.displayBalance, accountIds: Set(vm.currentAccounts.map(\.id))
        )
        guard !Task.isCancelled, monthOffset == offset else { return }
        pastTimeline = loaded
        loadedOffset = offset
    }

    // MARK: - Courbe

    private var shownDay: Int? { showWhatIf ? nil : chosenDay }

    private var simulated: [Double] {
        guard let timeline else { return [] }
        return showWhatIf && spending > 0 ? timeline.balances(spending: spending, on: simulationDay) : timeline.balances
    }

    /// La dépense imaginée tombe le jour choisi s'il est à venir, sinon aujourd'hui.
    private var simulationDay: Int {
        guard let timeline else { return 0 }
        return max(timeline.today, min(chosenDay ?? timeline.today, timeline.end - 1))
    }

    private var trace: CurveTrace {
        guard let timeline else { return CurveTrace(values: [0, 0]) }
        let values = simulated
        let selected = showWhatIf ? timeline.lowestDay(in: values) : shownDay ?? timeline.today
        let hasForecast = !timeline.isPast
        return CurveTrace(
            values: values,
            isSoftened: true,
            selected: selected,
            today: timeline.isPast ? nil : timeline.today,
            home: timeline.today,
            hasForecast: hasForecast,
            salary: hasForecast ? timeline.end : nil,
            lowest: hasForecast ? timeline.lowestStretch(in: values) : nil,
            reference: (values.min() ?? 0) < 0 ? 0 : nil,
            axis: axis(timeline)
        )
    }

    /// Début, aujourd'hui et fin du mois ; « Aujourd'hui » disparaît s'il touche un bord.
    private func axis(_ timeline: BalanceTimeline) -> [CurveAxisLabel] {
        let last = timeline.balances.count - 1
        guard last > 0 else { return [] }
        var labels = [CurveAxisLabel(index: 0, text: CurveDates.dayShort(timeline.date(0)))]
        let place = Double(timeline.today) / Double(last)
        if !timeline.isPast, place > 0.3, place < 0.7 {
            labels.append(CurveAxisLabel(index: timeline.today, text: "Aujourd’hui"))
        }
        labels.append(CurveAxisLabel(index: last, text: CurveDates.dayShort(timeline.date(last))))
        return labels
    }

    private var tone: CurveTone {
        if let timeline, timeline.isPast {
            return timeline.balances[min(shownDay ?? timeline.today, timeline.today)] < 0 ? .overdraft : .month(theme)
        }
        let lowest = timeline.map { $0.lowestBalance(in: simulated) } ?? vm.projectedBalance
        let afterCharges = vm.projectedBalance - (showWhatIf ? spending : 0)
        if min(lowest, afterCharges) < 0 { return .overdraft }
        if let shownDay, let timeline, timeline.balances.indices.contains(shownDay), timeline.balances[shownDay] < 0 { return .overdraft }
        if let budget = vm.dailyBudget, afterCharges / Double(budget.daysLeft) < Self.tightBudget { return .tight }
        return .month(theme)
    }

    private var reading: CurveReading {
        if showWhatIf, let timeline {
            let values = simulated
            let lowest = values[timeline.lowestDay(in: values)]
            return CurveReading(
                label: lowest < 0 ? "Au plus bas, il te manquera" : "Au plus bas, il te restera",
                value: abs(lowest).wholeEuros,
                figures: [CurveFigure(label: "Dépense imaginée", value: spending.wholeEuros)]
            )
        }
        guard let timeline, let day = shownDay, day != timeline.today, timeline.balances.indices.contains(day) else {
            return self.timeline.flatMap { $0.isPast ? pastReading($0) : nil } ?? todayReading
        }
        let balance = timeline.balances[day]
        let date = CurveDates.long(timeline.date(day))
        let items = timeline.items(on: day)
        let spent = -items.filter { $0.amount < 0 }.reduce(0) { $0 + $1.amount }
        let received = items.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
        let isPast = timeline.isPast || day < timeline.today
        let label: String
        if day == timeline.end, !timeline.isPast {
            label = "Au prochain salaire, \(CurveDates.short(timeline.date(day)))"
        } else if balance < 0 {
            label = isPast ? "\(date.capitalizedFirst), il te manquait" : "\(date.capitalizedFirst), il devrait te manquer"
        } else {
            label = isPast ? "\(date.capitalizedFirst), il te restait" : "\(date.capitalizedFirst), il devrait te rester"
        }
        return CurveReading(label: label, value: abs(balance).wholeEuros, figures: [
            CurveFigure(label: isPast ? "Dépensé" : "À payer", value: spent.wholeEuros),
            CurveFigure(label: isPast ? "Reçu" : "À recevoir", value: received.wholeEuros)
        ])
    }

    /// Mois terminé : tout ce qui a bougé sur le compte, opérations masquées comprises, pour expliquer le solde.
    private func pastReading(_ timeline: BalanceTimeline) -> CurveReading {
        let balance = timeline.balances[timeline.today]
        let received = timeline.items.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
        let spent = -timeline.items.filter { $0.amount < 0 }.reduce(0) { $0 + $1.amount }
        return CurveReading(
            label: "Au \(CurveDates.short(timeline.date(timeline.today))), il te \(balance < 0 ? "manquait" : "restait")",
            value: abs(balance).wholeEuros,
            figures: [
                CurveFigure(label: "Entré", value: received.wholeEuros),
                CurveFigure(label: "Sorti", value: spent.wholeEuros),
                CurveFigure(label: "Écart", value: (received - spent).wholeEuros)
            ]
        )
    }

    /// Le solde du compte ; « après charges » est dans la première carte.
    private var todayReading: CurveReading {
        CurveReading(
            label: vm.currentAccounts.count > 1 ? "Sur tes comptes" : "Sur ton compte",
            value: vm.displayBalance.currencyFormatted,
            caption: vm.lastSyncDate.map { "Mis à jour \($0.relativeLabel)" } ?? ""
        )
    }

    private var verdict: String {
        guard let timeline, spending > 0 else { return "Choisis un montant : la courbe montre ce qu’il te restera." }
        let values = simulated
        let day = timeline.lowestDay(in: values)
        let when = day == timeline.today ? "dès aujourd’hui" : "le \(CurveDates.short(timeline.date(day)))"
        if values[day] < 0 { return "Tu serais à découvert \(when)." }
        let perDay = (vm.projectedBalance - spending) / Double(max(1, vm.dailyBudget?.daysLeft ?? 1))
        return "Ça passe. Il te resterait \(max(0, perDay).wholeEuros) par jour jusqu’au salaire."
    }

    // MARK: - Cartes

    /// Quelques centimes d'écart d'arrondi ne méritent pas une ligne.
    private func isListed(_ item: BalanceTimeline.Item) -> Bool {
        item.id != BalanceTimeline.gapId || abs(item.amount) >= 1
    }

    // Pas de pile paresseuse : les blocs conditionnels y laissaient d'anciennes lignes à l'écran.
    @ViewBuilder
    private var list: some View {
        if monthOffset == 0 { notices() }
        if let timeline {
            if let chosenDay, !showWhatIf { dayCard(chosenDay, in: timeline) }
            if timeline.isPast {
                let received: Double = timeline.items.filter { $0.amount > 0 }.reduce(0) { $0 + $1.amount }
                let spent: Double = timeline.items.filter { $0.amount < 0 }.reduce(0) { $0 - $1.amount }
                totalsCard(income: received, expenses: spent, labels: ("Entré", "Sorti")) { _ in showPastOperations = true }
            } else {
                afterChargesCard
                totalsCard(income: vm.totalIncome, expenses: vm.totalExpenses, labels: ("Revenus", "Dépenses")) { isIncome in
                    navigationState.pendingAnalyseSubTab = isIncome ? .revenus : .expenses
                    navigationState.selectedTab = CurveTab.analysis
                }
                upcomingCard(timeline)
                if showsProject { CurveProjectCard(profile: profile, isMasked: prefs.maskAmounts) }
            }
            recentCard(timeline)
        }
    }

    private var showsProject: Bool {
        #if DEBUG
        // Captures d'écran automatiques.
        if UserDefaults.standard.bool(forKey: "courbeProjet") { return true }
        #endif
        return profile.showProjetImmo
    }

    /// Même montant que la carte « Après charges » de l'accueil classique.
    private var afterChargesCard: some View {
        CurveCard {
            Button { navigationState.selectedTab = CurveTab.charges } label: {
                VStack(alignment: .leading, spacing: 0) {
                    CurveCardTitle(text: "Après charges", showsChevron: true)
                    afterChargesAmount
                    chargesProgress
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if !alerts.isEmpty { alertsButton }
        }
        .sheet(isPresented: $showAlerts) {
            SmartAlertsSheet(alerts: alerts, maskAmounts: prefs.maskAmounts, onDismiss: { dismiss($0) })
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private var afterChargesAmount: some View {
        let after: Double = vm.projectedBalance
        let isShort = after < 0
        Text(after.currencyFormatted)
            .font(CurveFont.title)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .foregroundStyle(isShort ? CurvePalette.problem : CurvePalette.ink)
            .blur(radius: prefs.maskAmounts ? 12 : 0)
        if let budget = vm.dailyBudget {
            let text: String = isShort
                ? "Découvert prévu avant ton salaire"
                : "\(budget.perDay.wholeEuros) par jour jusqu’au \(CurveDates.short(budget.nextSalary))"
            Text(text)
                .font(.subheadline)
                .foregroundStyle(CurvePalette.dim)
                .blur(radius: prefs.maskAmounts && !isShort ? 6 : 0)
        }
    }

    /// Part des charges déjà passées, puis ce qui reste à payer et à recevoir.
    @ViewBuilder
    private var chargesProgress: some View {
        let total: Double = vm.recurringChargesPerMonth
        let remaining: Double = vm.recurringRemainingInPeriod
        let refunds: Double = vm.recurringRefundsRemainingInPeriod
        if total > 0.01 {
            CurveShareBar(parts: [((total - remaining) / total, theme.accentFill)])
                .padding(.top, 12)
        }
        if total > 0.01 || refunds > 0.01 {
            HStack {
                if total > 0.01 { legend(remaining.wholeEuros, "à venir", color: CurvePalette.ink) }
                Spacer(minLength: 8)
                if refunds > 0.01 { legend("+" + refunds.wholeEuros, "attendus", color: CurvePalette.plus) }
            }
            .padding(.top, 8)
        }
    }

    private var alertsButton: some View {
        let title: String = alerts.count == 1 ? "1 point à surveiller" : "\(alerts.count) points à surveiller"
        let isUrgent = alerts.contains { $0.kind == .lowBalance }
        return Button {
            HapticService.selection()
            showAlerts = true
        } label: {
            Label(title, systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isUrgent ? CurvePalette.problem : AppDesign.orange)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, -8)
    }

    private func legend(_ amount: String, _ text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(amount)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(color)
                .blur(radius: prefs.maskAmounts ? 6 : 0)
            Text(text).foregroundStyle(CurvePalette.dim)
        }
        .font(.subheadline)
        .lineLimit(1)
    }

    private func totalsCard(
        income: Double, expenses: Double, labels: (String, String), action: @escaping (_ isIncome: Bool) -> Void
    ) -> some View {
        CurveCard {
            HStack(spacing: 18) {
                total(labels.0, income, color: CurvePalette.plus) { action(true) }
                Rectangle().fill(CurvePalette.soft).frame(width: 1, height: 44)
                total(labels.1, expenses, color: CurvePalette.ink) { action(false) }
            }
        }
    }

    private func total(_ title: String, _ amount: Double, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline).foregroundStyle(CurvePalette.dim)
                Text(amount.wholeEuros)
                    .font(CurveFont.subtitle)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .blur(radius: prefs.maskAmounts ? 9 : 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// Opérations en attente à la banque. Les charges récurrentes restent sur la courbe et dans Charges.
    @ViewBuilder
    private func upcomingCard(_ timeline: BalanceTimeline) -> some View {
        let upcoming = timeline.items
            .filter { $0.kind == .pending }
            .sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        let planned: Double = upcoming.reduce(0) { $0 + $1.amount }
        if !upcoming.isEmpty {
            CurveCard {
                CurveCardTitle(
                    text: "En attente", trailing: planned.wholeEuros, isMasked: prefs.maskAmounts
                )
                ForEach(showsAllUpcoming ? upcoming : Array(upcoming.prefix(Self.shortList))) { item in
                    row(item, detail: "À la banque", date: item.date ?? timeline.date(item.day))
                }
                if upcoming.count > Self.shortList {
                    moreButton(showsAllUpcoming ? "Réduire" : "Voir les \(upcoming.count) opérations") {
                        withAnimation(AppMotion.easeShort) { showsAllUpcoming.toggle() }
                    }
                }
            }
        }
    }

    private func recentCard(_ timeline: BalanceTimeline) -> some View {
        let recent = timeline.items
            .filter { $0.day <= timeline.today && isListed($0) }
            .sorted { $0.day > $1.day }
            .prefix(Self.shortList)
        return CurveCard {
            CurveCardTitle(text: timeline.isPast ? "Opérations" : "Dernières opérations")
            if recent.isEmpty { emptyText("Aucune opération") }
            ForEach(Array(recent)) { item in
                row(item, detail: "\(item.detail) · \(title(item.day, in: timeline))")
            }
            moreButton("Toutes les opérations du mois") {
                if monthOffset == 0 { showPeriodExpenses = true } else { showPastOperations = true }
            }
        }
    }

    /// Jour touché sur la courbe.
    private func dayCard(_ day: Int, in timeline: BalanceTimeline) -> some View {
        let items = timeline.items(on: day).filter(isListed)
        return CurveCard {
            CurveCardTitle(text: title(day, in: timeline))
            if items.isEmpty { emptyText(day > timeline.today ? "Rien de prévu ce jour-là" : "Aucune opération ce jour-là") }
            ForEach(items) { row($0, detail: $0.detail) }
        }
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(CurvePalette.dim)
            .padding(.vertical, 8)
    }

    private func moreButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.selection()
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CurvePalette.dim)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, -8)
    }

    private func row(_ item: BalanceTimeline.Item, detail: String, date: Date? = nil) -> some View {
        Button { open(item) } label: {
            CurveRow(
                title: item.id == BalanceTimeline.gapId ? item.title : BankLabel.pretty(item.title),
                detail: detail,
                value: date != nil && item.amount < 0 ? (-item.amount).currencyFormatted : item.amount.signedCurrencyFormatted,
                valueColor: item.amount > 0 ? CurvePalette.plus : CurvePalette.ink,
                isMasked: prefs.maskAmounts,
                isStruck: item.isHidden,
                icon: icon(item),
                iconColor: iconColor(item),
                hasInitial: true,
                date: date
            )
        }
        .buttonStyle(.plain)
    }

    private func category(_ item: BalanceTimeline.Item) -> BanquePerso.Category? {
        item.kind == .past && item.amount < 0 ? categories.first { $0.name == item.detail } : nil
    }

    /// `nil` : l'initiale du nom.
    private func icon(_ item: BalanceTimeline.Item) -> String? {
        if item.id == BalanceTimeline.gapId { return "plus.forwardslash.minus" }
        switch item.kind {
        case .past:
            if item.amount < 0 { return category(item)?.icon }
            return (IncomeSource.allCases.first { $0.label == item.detail } ?? .other).icon
        case .pending, .charge: return nil
        case .refund: return IncomeSource.refund.icon
        case .salary: return IncomeSource.salary.icon
        }
    }

    private func iconColor(_ item: BalanceTimeline.Item) -> Color {
        item.amount > 0 ? CurvePalette.plus : category(item)?.color ?? CurvePalette.dim
    }

    private func title(_ day: Int, in timeline: BalanceTimeline) -> String {
        if timeline.isPast { return CurveDates.long(timeline.date(day)).capitalizedFirst }
        switch day - timeline.today {
        case 0: return "Aujourd’hui"
        case 1: return "Demain"
        case -1: return "Hier"
        default: return CurveDates.long(timeline.date(day)).capitalizedFirst
        }
    }

    // MARK: - Actions

    private func open(_ item: BalanceTimeline.Item) {
        guard let id = item.transactionId else {
            navigationState.selectedTab = CurveTab.charges
            return
        }
        transactionToEdit = vm.periodTransactions.first { $0.id == id } ?? vm.upcomingTransactions.first { $0.id == id } ?? stored(id)
    }

    /// Opération d'un mois passé, absente de l'accueil.
    private func stored(_ id: UUID) -> Transaction? {
        do {
            return try modelContext.fetch(FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { $0.id == id })).first
        } catch {
            AppLogger.data.error("Mois passé : opération introuvable — \(error.localizedDescription)")
            return nil
        }
    }

    private func dismiss(_ alert: SmartAlert) {
        HapticService.lightTap()
        SmartAlertStore.add([alert.id], to: .dismissed, profileId: profile.id)
        withAnimation(AppMotion.easeShort) { alerts.removeAll { $0.id == alert.id } }
        if alerts.isEmpty { showAlerts = false }
    }

    // MARK: - Calcul

    private func refresh() async {
        guard refreshKey.isActive, refreshKey.isReady else { return }
        if currentTimeline != nil {
            // Laisser l'accueil recharger ses opérations et regrouper les changements d'une même synchro.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
        }
        SmartAlertStore.savePeriod(start: vm.selectedPeriodStart, nextSalary: vm.nextSalaryDate, profileId: profile.id)
        let loaded = await RecurringOverview.load(container: profileManager.containerFor(profile), profileId: profile.id)
        guard !Task.isCancelled, vm.isCurrentPeriod else { return }
        let forecast = DashboardForecast(vm: vm, overview: loaded, profileId: profile.id)
        let updated = makeTimeline(forecast)
        if updated != currentTimeline {
            // Les jours se comptent depuis le début de période : si elle change, revenir à aujourd'hui.
            if monthOffset == 0, updated.start != currentTimeline?.start || updated.today != currentTimeline?.today {
                chosenDay = nil
            }
            currentTimeline = updated
        }
        let current = forecast.alerts()
        if current != alerts { withAnimation(AppMotion.easeShort) { alerts = current } }
    }

    private func makeTimeline(_ forecast: DashboardForecast) -> BalanceTimeline {
        let now = Date()
        let tomorrow = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let currentIds = Set(vm.currentAccounts.map(\.id))
        let past = vm.periodTransactions.compactMap { tx -> BalanceTimeline.Past? in
            guard !tx.isDeleted, tx.modelContext != nil, !tx.isPendingBankBooking, tx.date < tomorrow else { return nil }
            if let account = tx.account, !currentIds.contains(account.id) { return nil }
            return BalanceTimeline.Past(
                id: tx.id,
                date: tx.date,
                title: tx.listDisplayTitle,
                detail: tx.category?.name ?? (tx.type == .income ? tx.incomeSource?.label ?? "" : "Sans catégorie"),
                amount: tx.type == .income ? tx.amount : -tx.amount,
                isHidden: tx.isHidden
            )
        }
        let pending = vm.upcomingOnCurrentAccount.map { tx in
            BalanceTimeline.Expected(
                id: tx.id.uuidString, transactionId: tx.id, title: tx.listDisplayTitle, detail: "En attente à la banque",
                amount: tx.type == .income ? tx.amount : -tx.amount, date: tx.date, kind: .pending
            )
        }
        let planned = forecast.forecast.days.flatMap(\.events).filter { $0.kind != .salary }.map { event in
            BalanceTimeline.Expected(
                id: event.id, title: event.name, detail: event.isLate ? "Attendu, pas encore passé" : nil,
                amount: event.amount, date: event.date, kind: event.kind == .refund ? .refund : .charge
            )
        }
        return BalanceTimeline(
            start: vm.selectedPeriodStart,
            nextSalary: vm.nextSalaryDate,
            now: now,
            balance: vm.displayBalance,
            afterCharges: vm.projectedBalance,
            past: past,
            expected: pending + planned,
            salaryAmount: forecast.overview.salaryAmount
        )
    }
}

private extension BalanceTimeline {
    /// Solde le plus bas d'ici le salaire.
    func lowestBalance(in values: [Double]) -> Double {
        values.isEmpty ? 0 : values[lowestDay(in: values)]
    }
}

/// « Et si je dépensais… » : la courbe derrière suit le montant en direct.
private struct WhatIfSheet: View {
    @Binding var spending: Double
    let maximum: Double
    let verdict: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Et si tu dépensais…")
                .font(.headline)
            Text(spending.wholeEuros)
                .font(CurveFont.title)
                .monospacedDigit()
                .contentTransition(.numericText())
            Slider(value: $spending, in: 0...(maximum / 10).rounded(.up) * 10, step: 10) {
                Text("Montant")
            }
            HStack(spacing: 8) {
                ForEach([50.0, 100, 200, 300], id: \.self) { amount in
                    Button(amount.wholeEuros) {
                        HapticService.selection()
                        spending = min(amount, (maximum / 10).rounded(.up) * 10)
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(CurvePalette.soft, in: Capsule())
                    .buttonStyle(.plain)
                }
            }
            Text(verdict)
                .font(.subheadline)
                .foregroundStyle(CurvePalette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(CurvePalette.ink)
        .tint(CurvePalette.ink)
        .padding(CurvePalette.margin)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Projet immo

/// Accès au module « Projet immo & épargne », si le profil l'affiche sur l'accueil.
private struct CurveProjectCard: View {
    let profile: UserProfile
    let isMasked: Bool

    @State private var apercu: ProjetApercu?
    @Environment(\.modelContext) private var modelContext
    @Environment(AppEventBus.self) private var appEventBus

    var body: some View {
        NavigationLink {
            ProjetRootView(profileId: profile.id).toolbarVisibility(.visible, for: .navigationBar)
        } label: {
            CurveCard {
                CurveCardTitle(text: "Projet immo", showsChevron: true)
                if let apercu {
                    Text(ProjetFormat.euros(apercu.disponible))
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(CurvePalette.ink)
                        .blur(radius: isMasked ? 10 : 0)
                    Text("disponibles en \(apercu.horizon.libelle)" + (apercu.aFaire > 0 ? " · \(apercu.aFaire) à faire" : ""))
                        .font(.subheadline)
                        .foregroundStyle(CurvePalette.dim)
                        .padding(.bottom, 4)
                }
            }
        }
        .buttonStyle(.plain)
        // Au retour du module et après un import.
        .onAppear { apercu = ProjetApercu.charger(context: modelContext) }
        .onChange(of: appEventBus.transactionsChangedToken) { apercu = ProjetApercu.charger(context: modelContext) }
    }
}

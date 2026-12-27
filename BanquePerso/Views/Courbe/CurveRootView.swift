import SwiftUI
import SwiftData
import UIKit

/// Écrans de l'affichage en courbe. Les valeurs suivent `NavigationState.selectedTab`
/// (3 : réglages et 4 : recherche s'ouvrent par-dessus l'écran en cours).
enum CurveTab {
    static let month = 0
    static let analysis = 1
    static let wealth = 2
    static let settings = 3
    static let search = 4
    static let charges = 5

    static let all: [(value: Int, title: String)] = [
        (month, "Mois"), (charges, "Charges"), (analysis, "Analyse"), (wealth, "Patrimoine")
    ]

    static func isOverlay(_ tab: Int) -> Bool { tab == settings || tab == search }
}

/// État partagé par les en-têtes des quatre écrans.
@Observable
@MainActor
final class CurveChrome {
    var hasSettingsAlert = false
    var showAddOperation = false
    var showAddRefund = false
    /// « Et si je dépensais… », affiché par l'écran Mois.
    var showWhatIf = false
    var showAssistant = false
    var assistantUnavailable = false
    /// Écrans dont la courbe est à l'écran (pas recouverte par un détail), et leur couleur.
    /// La dernière page ouverte compte ; en la fermant, on retrouve la couleur de celle d'en dessous.
    private var visible: [Int: [(owner: UUID, tone: CurveTone)]] = [:]
    /// Courbe du dernier onglet affiché : celle du suivant part de là.
    @ObservationIgnored var lastCurve: CurveDeparture?

    func show(_ tab: Int, owner: UUID, tone: CurveTone) {
        var pages = visible[tab] ?? []
        if let index = pages.firstIndex(where: { $0.owner == owner }) {
            guard pages[index].tone != tone else { return }
            pages[index].tone = tone
        } else {
            pages.append((owner, tone))
        }
        visible[tab] = pages
    }

    /// Au changement de profil, l'ancien écran peut disparaître après l'arrivée du nouveau.
    func hide(_ tab: Int, owner: UUID) {
        guard visible[tab]?.contains(where: { $0.owner == owner }) == true else { return }
        visible[tab]?.removeAll { $0.owner == owner }
    }

    /// Heure et batterie en blanc sur les fonds foncés.
    func needsLightStatusBar(for tab: Int) -> Bool { visible[tab]?.last?.tone.isDark ?? false }
}

struct CurveRootView: View {
    let navigationState: NavigationState
    let profileManager: ProfileManager
    let analyseNewCount: Int
    let parametresHasError: Bool
    let reloadBadges: () -> Void

    @State private var chrome = CurveChrome()
    @State private var statusBar = LightStatusBar()
    /// Dernier écran principal : celui qu'on retrouve en fermant les réglages ou la recherche.
    @State private var screen = CurveTab.month
    @Environment(\.scenePhase) private var scenePhase

    private var profile: UserProfile { profileManager.activeProfile }
    private var theme: AccentTheme { ProfilePreferences.readAccentTheme(for: profile.id) }

    var body: some View {
        @Bindable var nav = navigationState
        @Bindable var bindableChrome = chrome
        TabView(selection: tabSelection) {
            ForEach(CurveTab.all, id: \.value) { tab in
                Tab(value: tab.value) {
                    NavigationStack { content(tab.value) }
                        .environment(\.curveTab, tab.value)
                        .environment(\.curveTone, tone(tab.value))
                        .tint(theme.accent)
                } label: {
                    // Texte seul, comme sur le prototype.
                    Text(tab.title)
                }
                .badge(tab.value == CurveTab.month && screen != CurveTab.month ? analyseNewCount : 0)
            }
        }
        .id(profile.id)
        .modelContainer(profileManager.containerFor(profile))
        .environment(chrome)
        .environment(\.dashboardAccentTheme, theme)
        .tint(CurvePalette.ink)
        .fullScreenCover(isPresented: overlayBinding(CurveTab.settings)) {
            NavigationStack(path: $nav.settingsPath) {
                SettingsView(showCloseButton: true)
                    .navigationDestination(for: NavigationState.SettingsRoute.self) { route in
                        switch route {
                        case .enableBankingReconnect:
                            EnableBankingSetupView(startReconnect: true)
                        }
                    }
            }
            .environment(chrome)
            .environment(\.curveTab, CurveTab.settings)
            .environment(\.curveTone, .month(theme))
        }
        #if DEBUG
        .fullScreenCover(isPresented: .constant(ScreenshotPage.requested != nil)) {
            ScreenshotPage(profile: profile, theme: theme)
        }
        #endif
        .sheet(isPresented: overlayBinding(CurveTab.search)) {
            GlobalSearchView()
        }
        .sheet(isPresented: $bindableChrome.showAddOperation) {
            AddTransactionView()
        }
        .sheet(isPresented: $bindableChrome.showAddRefund) {
            PlannedRefundEditorView(existing: nil) { AppEventBus.shared.emitTransactionsChanged() }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $bindableChrome.showAssistant) {
            let vm = DashboardViewModel.retainedViewModel(forProfileId: profile.id)
            FinanceAssistantView(
                periodStart: vm.selectedPeriodStart,
                periodEnd: vm.selectedPeriodEnd,
                profileTheme: theme,
                onClose: { chrome.showAssistant = false }
            )
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $nav.showEpargneCategorySheet) {
            EpargneCategoryDetailSheet(
                externalPeriodStart: navigationState.epargnePeriod?.start,
                externalPeriodEnd: navigationState.epargnePeriod?.end
            )
        }
        .alert("Assistant indisponible", isPresented: $bindableChrome.assistantUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("L’assistant nécessite Apple Intelligence sur cet iPhone.")
        }
        .onAppear {
            #if DEBUG
            // Captures d'écran automatiques : ouvrir directement un écran.
            let wanted = UserDefaults.standard.integer(forKey: "courbeEcran")
            if wanted != 0 { navigationState.selectedTab = wanted }
            #endif
            profileManager.clearHomePagerChromeProfileOverride()
            open(navigationState.selectedTab)
            chrome.hasSettingsAlert = parametresHasError
            reloadBadges()
            updateStatusBar()
        }
        .onDisappear { statusBar.isOn = false }
        .onChange(of: navigationState.selectedTab) { _, tab in
            HapticService.selection()
            if tab == CurveTab.settings {
                UserDefaults.standard.set(false, forKey: TabBadgeKeys.parametresKey(profileId: profile.id))
            }
            open(tab)
            reloadBadges()
        }
        .onChange(of: parametresHasError) { _, hasError in chrome.hasSettingsAlert = hasError }
        .onChange(of: wantsLightStatusBar) { updateStatusBar() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("reloadTabBadges"))) { _ in
            reloadBadges()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDesign.openHomeFromNotification)) { _ in
            navigationState.navigateToHome()
        }
    }

    @ViewBuilder
    private func content(_ tab: Int) -> some View {
        switch tab {
        case CurveTab.charges:
            ChargesView(accentTheme: theme, isCurve: true)
        case CurveTab.analysis:
            CurveAnalysisView(profile: profile, theme: theme)
        case CurveTab.wealth:
            CurveWealthView(profile: profile)
        default:
            DashboardView(profile: profile)
        }
    }

    private func open(_ tab: Int) {
        guard !CurveTab.isOverlay(tab) else { return }
        screen = tab
    }

    /// Les réglages et la recherche s'ouvrent par-dessus : la barre reste sur l'écran en cours.
    private var tabSelection: Binding<Int> {
        Binding(get: { screen }, set: { navigationState.selectedTab = $0 })
    }

    private func overlayBinding(_ tab: Int) -> Binding<Bool> {
        Binding(
            get: { navigationState.selectedTab == tab },
            set: { if !$0, navigationState.selectedTab == tab { navigationState.selectedTab = screen } }
        )
    }

    private var wantsLightStatusBar: Bool {
        guard scenePhase == .active else { return false }
        #if DEBUG
        if ScreenshotPage.requested != nil { return true }
        #endif
        switch navigationState.selectedTab {
        case CurveTab.search: return false
        case CurveTab.settings: return chrome.needsLightStatusBar(for: CurveTab.settings)
        default: return chrome.needsLightStatusBar(for: screen)
        }
    }

    private func tone(_ tab: Int) -> CurveTone {
        switch tab {
        case CurveTab.charges: return .charges(theme)
        case CurveTab.analysis: return .analysis(theme)
        case CurveTab.wealth: return .wealth(theme)
        default: return .month(theme)
        }
    }

    private func updateStatusBar() { statusBar.isOn = wantsLightStatusBar }
}

// MARK: - Boutons du haut

struct CurveTopBar: View {
    let reading: CurveReading
    let isMasked: Bool
    let isBusy: Bool
    /// 1 quand la courbe est réduite : le montant passe au milieu de la barre.
    let compact: CGFloat
    @Environment(CurveChrome.self) private var chrome
    @Environment(NavigationState.self) private var navigationState
    @Environment(ProfileManager.self) private var profileManager

    /// Au-delà, les profils passent dans le menu.
    private static var maxProfileButtons: Int { 3 }
    private var showsEveryProfile: Bool { profileManager.profiles.count <= Self.maxProfileButtons }

    var body: some View {
        HStack(spacing: 8) {
            profiles
            VStack(spacing: 0) {
                Text(reading.label)
                    .font(.caption)
                    .opacity(0.85)
                Text(reading.value)
                    .font(.headline)
                    .monospacedDigit()
                    .blur(radius: isMasked && reading.isAmount ? 8 : 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .opacity(isBusy ? Double(compact) * 0.6 : Double(compact))
            .allowsHitTesting(false)
            .accessibilityHidden(compact < 0.5)
            addMenu
            iconButton("magnifyingglass", label: "Rechercher") { navigationState.selectedTab = CurveTab.search }
        }
        .font(.callout.weight(.semibold))
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Le profil affiché en toutes lettres, les autres en initiale : une touche suffit pour changer.
    private var profiles: some View {
        HStack(spacing: 6) {
            ForEach(showsEveryProfile ? profileManager.profiles : [profileManager.activeProfile]) { profile in
                if profile.id == profileManager.activeProfile.id {
                    activeProfile
                } else {
                    Button {
                        HapticService.selection()
                        profileManager.switchToImmediate(profile)
                    } label: {
                        Text(profile.name.first.map { String($0).uppercased() } ?? "?")
                            .frame(width: CurveLayout.buttonHeight, height: CurveLayout.buttonHeight)
                            .background(Circle().strokeBorder(lineWidth: 1.5).opacity(0.4))
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Passer au profil \(profile.name)")
                }
            }
        }
        .fixedSize()
    }

    /// Rien d'autre à proposer que les réglages : on les ouvre d'une touche, sans menu.
    @ViewBuilder
    private var activeProfile: some View {
        if showsEveryProfile, !profileManager.activeProfile.showFinanceAssistant {
            Button {
                HapticService.selection()
                navigationState.navigateToSettings()
            } label: {
                profileLabel(icon: "gearshape.fill")
            }
            .accessibilityLabel("Profil \(profileManager.activeProfile.name) : réglages\(chrome.hasSettingsAlert ? ", à vérifier" : "")")
        } else {
            profileMenu
        }
    }

    private func profileLabel(icon: String) -> some View {
        HStack(spacing: 6) {
            Text(shortName(profileManager.activeProfile.name))
            Image(systemName: icon).font(.caption.weight(.bold)).opacity(0.85)
            if chrome.hasSettingsAlert {
                Circle().fill(CurvePalette.warning).frame(width: 8, height: 8)
            }
        }
        .padding(.horizontal, 14)
        .modifier(CurvePill())
    }

    private var profileMenu: some View {
        Menu {
            if !showsEveryProfile {
                Section("Profil") {
                    ForEach(profileManager.profiles) { profile in
                        Button {
                            HapticService.selection()
                            profileManager.switchToImmediate(profile)
                        } label: {
                            if profile.id == profileManager.activeProfile.id {
                                Label(profile.name, systemImage: "checkmark")
                            } else {
                                Text(profile.name)
                            }
                        }
                    }
                }
            }
            if profileManager.activeProfile.showFinanceAssistant {
                Button { openAssistant() } label: { Label("Assistant", systemImage: "waveform") }
            }
            Button { navigationState.navigateToSettings() } label: {
                Label(chrome.hasSettingsAlert ? "Réglages (à vérifier)" : "Réglages", systemImage: "gearshape")
            }
        } label: {
            profileLabel(icon: "chevron.down")
        }
        .accessibilityLabel("Profil \(profileManager.activeProfile.name) : assistant et réglages")
    }

    private func shortName(_ name: String) -> String {
        name.count > 12 ? name.prefix(11).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    private var addMenu: some View {
        Menu {
            Button { chrome.showAddOperation = true } label: { Label("Une opération", systemImage: "list.bullet") }
            Button { chrome.showAddRefund = true } label: {
                Label("Un remboursement attendu", systemImage: "arrow.uturn.backward")
            }
            Button {
                navigationState.selectedTab = CurveTab.month
                chrome.showWhatIf = true
            } label: {
                Label("Simuler une dépense", systemImage: "slider.horizontal.3")
            }
        } label: {
            Image(systemName: "plus")
                .frame(width: CurveLayout.buttonHeight)
                .modifier(CurvePill())
        }
        .accessibilityLabel("Ajouter")
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: CurveLayout.buttonHeight)
                .modifier(CurvePill())
        }
        .accessibilityLabel(label)
    }

    private func openAssistant() {
        Task { @MainActor in
            if await FinanceAssistantAvailability.check() {
                chrome.showAssistant = true
            } else {
                HapticService.error()
                chrome.assistantUnavailable = true
            }
        }
    }
}

/// Fond translucide, de la couleur du texte de l'écran.
private struct CurvePill: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(height: CurveLayout.buttonHeight)
            .background(Capsule().opacity(0.14))
            .contentShape(Capsule())
    }
}

// MARK: - Barre d'état

/// Heure et batterie en blanc : SwiftUI ne le permet pas sans passer toute l'app en sombre.
/// Une fenêtre transparente, qui laisse passer les touches, impose son style tant qu'elle est là.
@MainActor
private final class LightStatusBar {
    private final class Controller: UIViewController {
        override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    }

    private var window: UIWindow?

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            if isOn, window == nil {
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                guard let scene else {
                    isOn = false
                    return
                }
                let window = UIWindow(windowScene: scene)
                window.windowLevel = .normal + 1
                window.backgroundColor = .clear
                window.isUserInteractionEnabled = false
                let controller = Controller()
                controller.view.backgroundColor = .clear
                window.rootViewController = controller
                self.window = window
            }
            window?.isHidden = !isOn
        }
    }
}

import SwiftUI

/// Clés UserDefaults pour les pastilles des onglets (profile-scoped via ProfileStore.defaultsKey).
enum TabBadgeKeys {
    /// Compteur de nouvelles transactions (affiché sur l’onglet Accueil). Clé historique conservée pour UserDefaults.
    static let analyseNewTransactionsCount = "analyseTabNewTransactionsCount"
    static let parametresHasAccountError = "parametresHasAccountError"

    static var scopedAnalyseKey: String { ProfileStore.defaultsKey(analyseNewTransactionsCount) }
    static var scopedParametresKey: String { ProfileStore.defaultsKey(parametresHasAccountError) }

    /// Pastilles pour un profil donné (ex. page sous le doigt pendant le swipe accueil).
    static func analyseKey(profileId: UUID) -> String {
        ProfileStore.defaultsKey(analyseNewTransactionsCount, profileId: profileId)
    }

    static func parametresKey(profileId: UUID) -> String {
        ProfileStore.defaultsKey(parametresHasAccountError, profileId: profileId)
    }
}

struct ContentView: View {
    @Environment(NavigationState.self) private var navigationState
    @Environment(ProfileManager.self) private var profileManager
    @EnvironmentObject private var ebCallbackHandler: EnableBankingCallbackHandler
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(UserDefaultsKeys.curveDesign) private var curveDesign = true
    @State private var analyseNewCount: Int = 0
    @State private var parametresHasError: Bool = false
    @State private var showGlobalSearch = false

    var body: some View {
        ZStack {
            if curveDesign {
                CurveRootView(
                    navigationState: navigationState,
                    profileManager: profileManager,
                    analyseNewCount: analyseNewCount,
                    parametresHasError: parametresHasError,
                    reloadBadges: reloadBadges
                )
            } else {
                RootTabView(
                    navigationState: navigationState,
                    profileManager: profileManager,
                    analyseNewCount: analyseNewCount,
                    parametresHasError: parametresHasError,
                    reloadBadges: reloadBadges
                )
            }

            ebProcessingOverlay
            manualSyncOverlay
            backupImportOverlay
        }
        .animation(AppMotion.overlay, value: ebCallbackHandler.isProcessing)
        .animation(AppMotion.overlay, value: profileManager.syncState)
        .sheet(isPresented: syncFinishedBinding) {
            syncResultsSheet
        }
        .sheet(isPresented: backupImportFinishedBinding) {
            backupImportResultSheet
        }
        .alert("Erreur de sync", isPresented: syncErrorBinding) {
            Button("OK") { profileManager.syncState = .idle }
        } message: {
            if case .error(let msg) = profileManager.syncState {
                Text(msg)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadBadges() }
        }
        .onChange(of: profileManager.homePagerChromeProfileId) { _, _ in
            withAnimation(AppMotion.badgeSmooth) {
                reloadBadges()
            }
        }
        .onChange(of: profileManager.activeProfile.id) { _, _ in
            Task { @MainActor in
                await Task.yield()
                withAnimation(AppMotion.badgeSmooth) {
                    reloadBadges()
                }
            }
        }
    }

    
    // MARK: - Sync UI Helpers

    @ViewBuilder
    private var ebProcessingOverlay: some View {
        if ebCallbackHandler.isProcessing {
            SyncProgressOverlay(
                progress: ebCallbackHandler.progressValue,
                message: ebCallbackHandler.progressMessage,
                isSuccess: ebCallbackHandler.isSuccess
            )
            .transition(AnyTransition.opacity)
        }
    }

    @ViewBuilder
    private var manualSyncOverlay: some View {
        if case .syncing(let progress, let message) = profileManager.syncState {
            SyncProgressOverlay(progress: progress, message: message, isSuccess: false)
                .transition(AnyTransition.opacity)
        }
    }

    @ViewBuilder
    private var backupImportOverlay: some View {
        if case .backupImporting(let message, let progress) = profileManager.syncState {
            SyncProgressOverlay(
                progress: progress ?? 0,
                message: message,
                isSuccess: false,
                headline: "Restauration",
                indeterminate: progress == nil
            )
            .transition(AnyTransition.opacity)
        }
    }
    
    private var syncFinishedBinding: Binding<Bool> {
        Binding(
            get: {
                if case .finished = profileManager.syncState { return true }
                return false
            },
            set: { if !$0 { profileManager.syncState = .idle } }
        )
    }

    private var backupImportFinishedBinding: Binding<Bool> {
        Binding(
            get: {
                if case .backupImportFinished = profileManager.syncState { return true }
                return false
            },
            set: { if !$0 { profileManager.syncState = .idle } }
        )
    }
    
    private var syncErrorBinding: Binding<Bool> {
        Binding(
            get: {
                if case .error = profileManager.syncState { return true }
                return false
            },
            set: { if !$0 { profileManager.syncState = .idle } }
        )
    }
    
    @ViewBuilder
    private var syncResultsSheet: some View {
        if case .finished(let imported, let skipped) = profileManager.syncState {
            SyncResultsSummaryView(imported: imported, skipped: skipped) {
                profileManager.syncState = .idle
            }
        }
    }

    @ViewBuilder
    private var backupImportResultSheet: some View {
        if case .backupImportFinished(let result, let autoBackupFileName) = profileManager.syncState {
            BackupImportResultSheet(result: result, autoBackupFileName: autoBackupFileName) {
                profileManager.syncState = .idle
            }
        }
    }

    /// Relit les pastilles du profil visible. L'accueil affiché à l'écran vaut lecture : sans cela, la pastille n'était
    /// effacée qu'en *changeant* d'onglet et restait allumée quand l'app s'ouvre directement sur l'accueil.
    private func reloadBadges() {
        let pid = profileManager.profileForTabBarChrome.id
        if navigationState.selectedTab == 0, scenePhase == .active {
            NewTransactionBadge.markSeen(profileId: pid)
        }
        analyseNewCount = UserDefaults.standard.integer(forKey: TabBadgeKeys.analyseKey(profileId: pid))
        parametresHasError = UserDefaults.standard.bool(forKey: TabBadgeKeys.parametresKey(profileId: pid))
    }
}

// MARK: - Root Tab View Switch

struct RootTabView: View {
    let navigationState: NavigationState
    let profileManager: ProfileManager
    let analyseNewCount: Int
    let parametresHasError: Bool
    let reloadBadges: () -> Void

    @State private var showGlobalSearch = false

    var body: some View {
        if #available(iOS 17, *) {
            ModernTabView(
                navigationState: navigationState,
                profileManager: profileManager,
                analyseNewCount: analyseNewCount,
                parametresHasError: parametresHasError,
                reloadBadges: reloadBadges
            )
        } else {
            LegacyTabView(
                navigationState: navigationState,
                profileManager: profileManager,
                analyseNewCount: analyseNewCount,
                parametresHasError: parametresHasError,
                reloadBadges: reloadBadges,
                showGlobalSearch: $showGlobalSearch
            )
        }
    }
}

// MARK: - Modern TabView (iOS 17+)

struct ModernTabView: View {
    /// Thème de la barre d’onglets / teinte : suit le profil « chrome » (pas seulement `activeProfile` après idle).
    private var tabChromeTheme: AccentTheme {
        ProfilePreferences.readAccentTheme(for: profileManager.profileForTabBarChrome.id)
    }

    private var tabChromeAccent: Color { tabChromeTheme.accent }
    let navigationState: NavigationState
    let profileManager: ProfileManager
    let analyseNewCount: Int
    let parametresHasError: Bool
    let reloadBadges: () -> Void

    var body: some View {
        @Bindable var nav = navigationState
        TabView(selection: $nav.selectedTab) {
            Tab("Accueil", systemImage: "house", value: 0) {
                NavigationStack {
                    ProfileSwitcherContainer()
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            .badge(analyseNewCount > 0 ? analyseNewCount : 0)

            Tab("Analyse", systemImage: "chart.pie.fill", value: 1) {
                TransactionListView()
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }

            if profileManager.profileForTabBarChrome.showBourse {
                Tab("Bourse", systemImage: "chart.line.uptrend.xyaxis", value: 2) {
                    PortfolioView()
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }

            Tab("Paramètres", systemImage: "gearshape", value: 3) {
                NavigationStack(path: $nav.settingsPath) {
                    SettingsView(showCloseButton: false)
                        .navigationDestination(for: NavigationState.SettingsRoute.self) { route in
                            switch route {
                            case .enableBankingReconnect:
                                EnableBankingSetupView(startReconnect: true)
                            }
                        }
                }
                .toolbarBackground(tabChromeTheme.background, for: .navigationBar)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
            .badge(parametresHasError ? Text("!") : nil)

            Tab(value: 4, role: .search) {
                GlobalSearchView(isEmbeddedInTab: true)
                    .id(profileManager.profileForTabBarChrome.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .tint(tabChromeAccent)
        .toolbarBackground(tabChromeTheme.background, for: .tabBar)
        .animation(AppMotion.chromeEase, value: nav.selectedTab)
        .animation(AppMotion.chromeEase, value: profileManager.profileForTabBarChrome.id)
        .animation(AppMotion.chromeBourseSpring, value: profileManager.profileForTabBarChrome.showBourse)
        .onChange(of: navigationState.selectedTab) { _, newValue in
            HapticService.selection()
            if newValue == 3 {
                UserDefaults.standard.set(false, forKey: TabBadgeKeys.parametresKey(profileId: profileManager.profileForTabBarChrome.id))
            }
            reloadBadges()
        }
        .onAppear { reloadBadges() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("reloadTabBadges"))) { _ in
            reloadBadges()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDesign.openHomeFromNotification)) { _ in
            navigationState.navigateToHome()
        }
        .sheet(isPresented: $nav.showEpargneCategorySheet) {
            EpargneCategoryDetailSheet(
                externalPeriodStart: navigationState.epargnePeriod?.start,
                externalPeriodEnd: navigationState.epargnePeriod?.end
            )
        }
    }
}

// MARK: - Legacy TabView (iOS < 17)

struct LegacyTabView: View {
    private var tabChromeTheme: AccentTheme {
        ProfilePreferences.readAccentTheme(for: profileManager.profileForTabBarChrome.id)
    }

    private var tabChromeAccent: Color { tabChromeTheme.accent }
    let navigationState: NavigationState
    let profileManager: ProfileManager
    let analyseNewCount: Int
    let parametresHasError: Bool
    let reloadBadges: () -> Void
    @Binding var showGlobalSearch: Bool

    var body: some View {
        @Bindable var nav = navigationState
        TabView(selection: $nav.selectedTab) {
            NavigationStack {
                ProfileSwitcherContainer()
            }
            .badge(analyseNewCount > 0 ? analyseNewCount : 0)
            .tag(0)
            .tabItem {
                Label("Accueil", systemImage: "house")
            }

            TransactionListView()
                .tag(1)
                .tabItem {
                    Label("Analyse", systemImage: "chart.pie.fill")
                }

            if profileManager.profileForTabBarChrome.showBourse {
                PortfolioView()
                    .tag(2)
                    .tabItem {
                        Label("Bourse", systemImage: "chart.line.uptrend.xyaxis")
                    }
            }

            NavigationStack(path: $nav.settingsPath) {
                SettingsView(showCloseButton: false)
                    .navigationDestination(for: NavigationState.SettingsRoute.self) { route in
                        switch route {
                        case .enableBankingReconnect:
                            EnableBankingSetupView(startReconnect: true)
                        }
                    }
            }
            .toolbarBackground(tabChromeTheme.background, for: .navigationBar)
            .badge(parametresHasError ? "!" : nil)
            .tag(3)
            .tabItem {
                Label("Paramètres", systemImage: "gearshape")
            }
        }
        .tint(tabChromeAccent)
        .toolbarBackground(tabChromeTheme.background, for: .tabBar)
        .animation(AppMotion.chromeEase, value: nav.selectedTab)
        .animation(AppMotion.chromeEase, value: profileManager.profileForTabBarChrome.id)
        .animation(AppMotion.chromeBourseSpring, value: profileManager.profileForTabBarChrome.showBourse)
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: 10) {
                Button {
                    showGlobalSearch = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(Circle().fill(tabChromeTheme.accentFill.opacity(0.9)))
                        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
                }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 58)
        }
        .onChange(of: navigationState.selectedTab) { _, newValue in
            HapticService.selection()
            if newValue == 3 {
                UserDefaults.standard.set(false, forKey: TabBadgeKeys.parametresKey(profileId: profileManager.profileForTabBarChrome.id))
            }
            reloadBadges()
        }
        .onAppear { reloadBadges() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("reloadTabBadges"))) { _ in
            reloadBadges()
        }
        .onReceive(NotificationCenter.default.publisher(for: AppDesign.openHomeFromNotification)) { _ in
            navigationState.navigateToHome()
        }
        .sheet(isPresented: $showGlobalSearch) {
            GlobalSearchView()
                .id(profileManager.profileForTabBarChrome.id)
        }
        .sheet(isPresented: $nav.showEpargneCategorySheet) {
            EpargneCategoryDetailSheet(
                externalPeriodStart: navigationState.epargnePeriod?.start,
                externalPeriodEnd: navigationState.epargnePeriod?.end
            )
        }
    }
}

// MARK: - Profile Switcher Container (Horizontal Dashboard)

struct ProfileSwitcherContainer: View {
    @Environment(ProfileManager.self) private var profileManager

    /// Fond aligné sur la page sous le doigt — pas `ThemeStore` (lié au profil *actif* seulement après idle).
    private var chromeAccentTheme: AccentTheme {
        ProfilePreferences.readAccentTheme(for: profileManager.profileForTabBarChrome.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            if profileManager.profiles.count > 1 {
                profilePicker
                    .padding(.horizontal, AppDesign.horizontalPadding)
                    .padding(.top, 4)
                    .padding(.bottom, 4)
            }

            ProfileHomeHorizontalPager()
                .ignoresSafeArea(edges: .bottom)
        }
        .background(chromeAccentTheme.background)
        .animation(AppMotion.chromeEase, value: profileManager.profileForTabBarChrome.id)
        .onChange(of: profileManager.activeProfile) { _, _ in
            // Décale le haptique du run loop où `switchToImmediate` met à jour l’@Observable (moins de contention).
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 45_000_000)
                HapticService.selection()
            }
        }
    }

    // MARK: - Profile Picker (Pill)

    @Namespace private var profilePickerNamespace

    private var profilePicker: some View {
        let chromeProfile = profileManager.profileForTabBarChrome
        return HStack(spacing: 4) {
            ForEach(profileManager.profiles) { profile in
                let isSelected = chromeProfile.id == profile.id
                Button {
                    guard !isSelected else { return }
                    // Switch immédiat : évite d'ajouter une animation globale au changement de profil.
                    profileManager.switchToImmediate(profile)
                } label: {
                    let pillTheme = ProfilePreferences.readAccentTheme(for: profile.id)
                    HStack(spacing: 6) {
                        Image(systemName: profile.icon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(profile.name)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? pillTheme.accent : pillTheme.accent.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius, style: .continuous)
                                .fill(pillTheme.cardBackground)
                                .cardShadow()
                        }
                    }
                }
                .buttonStyle(.plain)
                .scaleEffect(isSelected ? 1.0 : 0.94)
                .opacity(isSelected ? 1.0 : 0.7)
            }
        }
        .padding(4)
        // Pilules suivent `profileForTabBarChrome` : spring léger + transition douce (évite le rendu « dur » de `.animation(nil)`).
        .contentTransition(.interpolate)
        // Pendant le swipe, `chromeProfile.id` (override pager) change : on anime.
        // À la fin du swipe, `activeProfile` change aussi : on désactive les animations implicites
        // pour éviter le micro-sacc de fin.
        .animation(AppMotion.pillSpring, value: chromeProfile.id)
        .animation(.none, value: profileManager.activeProfile.id)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous)
                .fill(AppDesign.captionColor.opacity(AppPolish.pillStripBackgroundOpacity))
        )
    }
}

// MARK: - Dedicated Sync Components (Consolidated for Scope Visibility)

struct SyncProgressOverlay: View {
    let progress: Double
    let message: String
    let isSuccess: Bool
    /// Si non nil, remplace le titre « Synchronisation en cours » (ex. import sauvegarde).
    var headline: String? = nil
    /// Barre indéterminée (import JSON long sur le main thread).
    var indeterminate: Bool = false

    private var titleText: String {
        if isSuccess { return "Terminé !" }
        if let headline { return headline }
        return "Synchronisation en cours"
    }

    var body: some View {
        ZStack {
            AppDesign.accentFill
                .ignoresSafeArea()

            VStack(spacing: 32) {
                if isSuccess {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Image(systemName: indeterminate ? "arrow.down.doc.fill" : "arrow.triangle.2.circlepath")
                        .font(.system(size: 56, weight: .light))
                        .foregroundStyle(.white)
                        .symbolVariant(.fill)
                        .symbolEffect(.bounce, options: .repeating)
                }

                VStack(spacing: 12) {
                    Text(titleText)
                        .font(.title2.bold())
                        .foregroundStyle(.white)

                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .id(message)
                }

                if !isSuccess {
                    if indeterminate {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(1.35)
                    } else {
                        ProgressView(value: progress, total: 1.0)
                            .progressViewStyle(.linear)
                            .tint(.white)
                            .background(Color.black.opacity(0.2))
                            .clipShape(Capsule())
                            .frame(maxWidth: 240)
                            .animation(AppMotion.syncProgress, value: progress)
                    }
                }
            }
            .animation(AppMotion.syncSuccess, value: isSuccess)
        }
        .zIndex(1000)
        .allowsHitTesting(true)
    }
}

// MARK: - Récap import sauvegarde JSON

private struct BackupImportResultSheet: View {
    let result: BackupService.ImportResult
    let autoBackupFileName: String?
    let onDismiss: () -> Void
    @Environment(NavigationState.self) private var navigationState
    @Environment(ProfileManager.self) private var profileManager

    var body: some View {
        NavigationStack {
            List {
                // Hero
                Section {
                    HStack(spacing: 16) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(AppDesign.emerald)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Import r\u{00E9}ussi")
                                .font(.headline)
                            Text("Toutes vos donn\u{00E9}es ont \u{00E9}t\u{00E9} restaur\u{00E9}es.")
                                .font(.subheadline)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    .padding(.vertical, 6)
                }

                // Compteurs
                Section("Donn\u{00E9}es import\u{00E9}es") {
                    if result.profilesRestored > 1 {
                        resultRow(icon: "person.2.fill", color: .blue,
                                  label: "Profils", count: result.profilesRestored)
                    }
                    resultRow(icon: "arrow.left.arrow.right", color: .orange,
                              label: "Transactions", count: result.transactionsImported)
                    if result.accountsImported > 0 {
                        resultRow(icon: "building.columns.fill", color: .teal,
                                  label: "Comptes", count: result.accountsImported)
                    }
                    if result.categoriesImported > 0 {
                        resultRow(icon: "tag.fill", color: .purple,
                                  label: "Cat\u{00E9}gories", count: result.categoriesImported)
                    }
                    if result.rulesImported > 0 {
                        resultRow(icon: "wand.and.stars", color: .indigo,
                                  label: "R\u{00E8}gles automatiques", count: result.rulesImported)
                    }
                    if result.finaryAccountsImported > 0 {
                        resultRow(icon: "chart.line.uptrend.xyaxis", color: .green,
                                  label: "Comptes Finary", count: result.finaryAccountsImported)
                    }
                    if result.manualAccountsImported > 0 {
                        resultRow(icon: "briefcase.fill", color: .brown,
                                  label: "Comptes manuels", count: result.manualAccountsImported)
                    }
                    if result.savingsGoalsImported > 0 {
                        resultRow(icon: "target", color: .mint,
                                  label: "Objectifs d\u{2019}\u{00E9}pargne", count: result.savingsGoalsImported)
                    }
                    if result.snapshotsImported + result.epargneSnapshotsImported > 0 {
                        resultRow(icon: "chart.bar.fill", color: .gray,
                                  label: "Snapshots", count: result.snapshotsImported + result.epargneSnapshotsImported)
                    }
                }

                // Backup de sécurité
                if let fileName = autoBackupFileName {
                    Section {
                        HStack(spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.body)
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.green)
                                .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Backup de s\u{00E9}curit\u{00E9} cr\u{00E9}\u{00E9}")
                                    .font(AppTypography.rowTitle)
                                Text(fileName)
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.captionColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.vertical, 2)
                        Text("Accessible dans Fichiers \u{2192} Sur mon iPhone \u{2192} Ma banque")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                    } header: {
                        Text("S\u{00E9}curit\u{00E9}")
                    }
                }

                // Prochaines étapes si reconnexion nécessaire
                if profileManager.postImportNeedsReconnect {
                    Section {
                        Button {
                            onDismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                navigationState.navigateToSettings()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.body)
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(Color.orange)
                                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Connecter ma banque")
                                        .font(AppTypography.rowTitle)
                                        .foregroundStyle(AppDesign.titleColor)
                                    Text("Vos connexions Enable Banking et Finary doivent \u{00EA}tre r\u{00E9}activ\u{00E9}es.")
                                        .font(.caption)
                                        .foregroundStyle(AppDesign.captionColor)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    } header: {
                        Text("Prochaine \u{00E9}tape")
                    } footer: {
                        Text("Les cl\u{00E9}s de connexion bancaire ne sont pas incluses dans la sauvegarde pour des raisons de s\u{00E9}curit\u{00E9}.")
                    }
                }
            }
            .navigationTitle("Import termin\u{00E9}")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Retour \u{00E0} Ma banque") { onDismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    @ViewBuilder
    private func resultRow(icon: String, color: Color, label: String, count: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))
            Text(label)
                .font(AppTypography.rowTitle)
            Spacer()
            Text("\(count)")
                .font(AppTypography.rowTitle)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.captionColor)
        }
        .padding(.vertical, 2)
    }
}

struct SyncResultsSummaryView: View {
    let imported: [ImportedTransactionSummary]
    let skipped: Int
    let onDismiss: () -> Void
    
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(imported.count) transactions importées")
                                .font(.headline)
                            if skipped > 0 {
                                Text("\(skipped) transactions déjà présentes")
                                    .font(.subheadline)
                                    .foregroundStyle(AppDesign.captionColor)
                            }
                        }
                        Spacer()
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title)
                            .foregroundStyle(AppDesign.emerald)
                    }
                    .padding(.vertical, 8)
                }
                
                if !imported.isEmpty {
                    Section("Transactions ajoutées") {
                        ForEach(imported) { tx in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tx.label)
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                        .lineLimit(1)
                                    Text(tx.date.formatted(date: .abbreviated, time: .omitted))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                
                                Spacer()
                                
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(tx.amount.currencyFormatted)
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                        .foregroundStyle(tx.isCredit ? .green : .primary)
                                    Text(tx.accountName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else {
                    Section {
                        Text("Aucune nouvelle transaction n'a été trouvée.")
                            .foregroundStyle(.secondary)
                            .italic()
                    }
                }
            }
            .navigationTitle("Résultat Sync")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Continuer") {
                        onDismiss()
                    }
                }
            }
        }
    }
}

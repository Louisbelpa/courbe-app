import SwiftUI
import SwiftData
import Foundation

struct DashboardView: View {
    /// Fourni par `.modelContainer(containerFor(profile))` sur chaque onglet Accueil (pas le seul conteneur racine du profil actif).
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var finaryAccounts: [FinaryAccount]
    @Environment(ProfilePreferences.self) private var prefs
    @Environment(\.dashboardAccentTheme) private var dashboardAccentTheme
    /// Thème d’affichage de cette page (profil du dashboard), indépendant du profil « actif » global pendant un swipe.
    private var dashTheme: AccentTheme {
        dashboardAccentTheme ?? prefs.currentTheme
    }
    private var maskAmounts: Bool { prefs.maskAmounts }
    private var savingsGoalPercent: Int { profile.savingsGoalPercent }
    @State private var epargneLastPeriodStart: Double = 0
    @State private var epargneLastPeriodEnd: Double = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(NavigationState.self) private var navigationState
    let profile: UserProfile

    @AppStorage(UserDefaultsKeys.curveDesign) private var curveDesign = true
    @State private var showUpcomingSheet = false
    @State private var showPeriodExpenses = false
    @State private var showChargesNavigation = false
    @State private var showIncomesNavigation = false
    @State private var showExpensesNavigation = false
    @State private var showFinanceAssistant = false
    @State private var fabVisible = true
    @State private var isRecentExpanded = false
    @State private var transactionToEdit: Transaction?
    @State private var reconnectSyncTask: Task<Void, Never>?
    /// Jours restants avant expiration du consentement EB (≤ 7 ⇒ bannière). Calculé à l'apparition.
    @State private var ebSessionExpiryDays: Int? = nil
    @State private var ebExpiryBannerDismissed = false
    /// Dernier incident de sync (session expirée, échec de récupération, suppression bloquée).
    @State private var syncIssue: SyncIssue? = nil
    @State private var syncIssueDismissed = false
    /// Sync / nettoyage EB reportés après le swipe TabView pour ne pas bloquer l’animation.
    @State private var deferredWarmAppearSyncTask: Task<Void, Never>?
    /// Instance unique par `profile.id` (persistante même si le pager horizontal recycle la vue hors écran).
    private var vm: DashboardViewModel {
        DashboardViewModel.retainedViewModel(forProfileId: profile.id)
    }

    /// Contexte explicite du profil actif
    private var activeContext: ModelContext { profileManager.containerFor(profile).mainContext }


    /// État des bases (la sienne, celle des dates de salaire) au dernier rechargement complet.
    @State private var reloadedStoreState: [Int]?
    @State private var editReloadTask: Task<Void, Never>?

    private var salaryContext: ModelContext {
        profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
    }

    private var storeChangedSinceReload: Bool {
        let contexts = [activeContext, salaryContext]
        if contexts.contains(where: \.hasChanges) { return true }
        return contexts.map { StoreChangeTracker.generation(of: $0.container) } != reloadedStoreState
    }

    private func reloadFromStore() {
        let ctx = activeContext
        vm.refreshSalaryDates(
            context: salaryContext,
            salaryDay: profileManager.effectiveSalaryDay(for: profile),
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        vm.loadPeriodTransactions(
            context: ctx,
            accounts: freshAccounts(from: ctx),
            categories: freshCategories(from: ctx),
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
        vm.saveCurrentSnapshot()
        reloadedStoreState = [ctx, salaryContext].map { StoreChangeTracker.generation(of: $0.container) }
    }

    /// Après une modification : toutes les pages d'accueil sont prévenues, mais seule celle du profil affiché se recalcule
    /// à coup sûr. Les autres ne le font que si leurs propres données ont bougé.
    private func scheduleReloadAfterEdit() {
        editReloadTask?.cancel()
        if vm.holdsDeletedTransactions {
            reloadFromStore()
            return
        }
        editReloadTask = Task { @MainActor in
            // Laisser finir l'animation en cours et regrouper les modifications rapprochées.
            try? await Task.sleep(for: AppMotion.reloadDelay)
            guard !Task.isCancelled, profileManager.profiles.contains(where: { $0.id == profile.id }) else { return }
            guard profile.id == profileManager.activeProfile.id || storeChangedSinceReload else { return }
            reloadFromStore()
        }
    }

    private func freshAccounts(from ctx: ModelContext) -> [Account] {
        (try? ctx.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)]))) ?? []
    }
    private func freshCategories(from ctx: ModelContext) -> [Category] {
        (try? ctx.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\Category.sortOrder)]))) ?? []
    }

    private var categoryColorSignature: String {
        // Signature équatable pour détecter immédiatement un changement de couleur
        // (ex: "Catégorie Épargne") depuis les réglages.
        let epargneHex = categories.first {
            $0.name.localizedCaseInsensitiveContains("pargne") || $0.name.localizedCaseInsensitiveContains("livret")
        }?.colorHex ?? ""
        let chargesHex = categories.first {
            let lower = $0.name.lowercased()
            return lower.contains("abonn") || lower.contains("charge") || lower.contains("facture")
        }?.colorHex ?? ""
        return "\(epargneHex)|\(chargesHex)"
    }

    private var totalFinary: Double {
        guard profile.showBourse else { return 0 }
        return finaryAccounts.filter { !$0.isHidden && $0.isInvestment }.reduce(0) { $0 + $1.balance }
    }

    private var totalEpargneDisplay: Double {
        vm.totalEpargne + totalFinary
    }

    @EnvironmentObject private var networkMonitor: NetworkMonitor
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus

    private var salaryDay: Int { profileManager.effectiveSalaryDay(for: profile) }

    private var salaryPeriodDefaultsProfileId: UUID {
        profileManager.salaryPeriodSourceProfileId(for: profile)
    }

    private var epargneCategoryColorLive: Color {
        categories.first {
            $0.name.localizedCaseInsensitiveContains("pargne") ||
            $0.name.localizedCaseInsensitiveContains("livret")
        }?.color ?? dashTheme.accent
    }

    // MARK: - Chargement dashboard (froid / retour swipe)

    /// Remplissage complet depuis SwiftData quand il n’y a pas de snapshot mémoire.
    private func fillDashboardFromDatabaseCold(ctx: ModelContext, prefetchedAccounts: [Account]? = nil, prefetchedCategories: [Category]? = nil) {
        vm.fillFromDatabase(
            profile: profile, profileManager: profileManager, context: ctx,
            accounts: prefetchedAccounts ?? freshAccounts(from: ctx),
            categories: prefetchedCategories ?? freshCategories(from: ctx)
        )
    }

    /// Après retour sur l’accueil profil « warm » : recalcul solde + EB + auto-sync (découplé du snap du pager horizontal).
    ///
    /// Dans tous les cas, recharge d’abord les transactions depuis SwiftData (immédiat, sans réseau) :
    /// - un BGTask / la sync d’un autre profil peut avoir importé de nouvelles données depuis le dernier snapshot ;
    /// - si `performAutoSync` est bloqué par `isSyncingInBackground` (race avec `scheduleSceneActiveRefresh`),
    ///   les données sont quand même fraîches immédiatement.
    ///
    /// Quand `preserveBalancesWithoutAsyncRefresh` est vrai (sync API throttlée < 30 min) :
    /// - ne pas appeler `finalizeDeferredSnapshotBalanceRecalculation` (évite `restoreCachedApiBalance` + `updateProjectedBalance`) ;
    /// - ne pas appeler `runOnAppearAutoSync` : sinon `isOnAppearAutoSyncRunning` affiche le squelette « solde après charges »,
    ///   et `performAutoSync` / `refreshApiBalance` relancent `refreshUpcomingBalanceCache` → montant qui bouge sans nouvelle donnée.
    private func scheduleDeferredWarmAppearSync(profileId: UUID, preserveBalancesWithoutAsyncRefresh: Bool = false) {
        deferredWarmAppearSyncTask?.cancel()
        deferredWarmAppearSyncTask = Task { @MainActor in
            defer { deferredWarmAppearSyncTask = nil }
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            // Une seule vague de mises à jour après la fin du scroll page (évite un pic juste après `Task.yield()`).
            if !preserveBalancesWithoutAsyncRefresh {
                vm.finalizeDeferredSnapshotBalanceRecalculation(profileId: profileId)
            }
            let ctx = activeContext
            EnableBankingService.cleanOrphanedEBAccounts(modelContext: ctx, profileId: profileId.uuidString)
            let accs = freshAccounts(from: ctx)
            let cats = freshCategories(from: ctx)
            // Solde éventuellement rafraîchi par une tâche de fond : à reprendre en même temps que ses opérations,
            // sinon une charge débitée serait comptée d'un seul côté. Sans effet si le solde n'a pas changé.
            vm.adoptPersistedApiBalance(profileId: profileId)
            // Rechargement SwiftData immédiat dans tous les cas (pas de réseau, pas de squelette).
            // Garantit que les données sont à jour même si performAutoSync est bloqué par isSyncingInBackground.
            vm.loadPeriodTransactions(
                context: ctx,
                accounts: accs,
                categories: cats,
                defaultsProfileId: salaryPeriodDefaultsProfileId,
                hadNewTransactions: false
            )
            vm.saveCurrentSnapshot()
            if preserveBalancesWithoutAsyncRefresh {
                return
            }
            let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
            vm.runOnAppearAutoSync(
                context: ctx,
                salaryDetectionContext: salaryCtx,
                accounts: accs,
                categories: cats,
                profileId: profileId,
                salaryDay: profileManager.effectiveSalaryDay(for: profile),
                defaultsProfileId: salaryPeriodDefaultsProfileId
            )
        }
    }

    /// Logique `onAppear` extraite pour ne pas saturer l’inférence de types de `body`.
    private func onDashboardAppear() {
        // Échéance du consentement EB (lecture Keychain/UserDefaults — une fois à l'apparition, pas à chaque render).
        ebSessionExpiryDays = EnableBankingService.daysUntilSessionExpiry(profileId: profile.id.uuidString)
        refreshSyncIssue()

        // Backup auto quotidien — fire-and-forget, throttle interne 24 h.
        // Déclenché uniquement depuis le profil actif pour éviter N exports simultanés en mode multi-profil.
        if profile.id == profileManager.activeProfile.id {
            Task { await AutoBackupService.runIfNeeded(profileManager: profileManager) }
        }

        let pid = profile.id
        // Avant d’assigner `activeProfileId` : savoir si le VM affichait déjà *ce* profil.
        // Sinon le garde dans `prepareWarmAppearanceIfAlreadyReady` serait toujours vrai après assignation,
        // et on sauterait `restoreSnapshot` en revenant d’un autre profil → mauvais montants / solde après charges.
        let vmAlreadyShowingThisProfile = (vm.activeProfileId == pid)
        vm.activeProfileId = pid
        let ctx = activeContext
        let profileWasWarm = vm.hasAppeared

        if profileWasWarm {
            if vmAlreadyShowingThisProfile, vm.prepareWarmAppearanceIfAlreadyReady(profileId: pid) {
                // Chaque page accueil a son propre `DashboardViewModel` : l’état du profil est déjà en mémoire.
                // Rafraîchit lastSyncDate depuis UserDefaults au cas où un sync arrière-plan aurait tourné
                // pendant que l’utilisateur était sur un autre profil.
                if let freshDate = ProfilePreferencesStore.store(for: pid).lastRefreshDate {
                    vm.lastSyncDate = freshDate
                }
                let syncIsStale = ProfilePreferencesStore.store(for: pid).canAutoSync()
                scheduleDeferredWarmAppearSync(profileId: pid, preserveBalancesWithoutAsyncRefresh: !syncIsStale)
                return
            }
            var restored = false
            restored = vm.restoreSnapshot(for: pid, deferBalanceRecalculation: true)
            if restored, vm.selectedPeriodOffset > vm.maxHistoryOffset {
                vm.selectedPeriodOffset = vm.maxHistoryOffset
            }
            if restored {
                // Re-lire lastSyncDate depuis UserDefaults : le snapshot peut être stale
                // si une sync a eu lieu entre deux visites de ce profil.
                if let freshDate = ProfilePreferencesStore.store(for: pid).lastRefreshDate {
                    vm.lastSyncDate = freshDate
                }
                // Lancer la sync si le throttle de 30 min est écoulé, même en mode warm.
                // Avant : on passait `!vmAlreadyShowingThisProfile` (= true au switch de profil)
                // ce qui bloquait toujours la sync au retour sur un profil non actif.
                let syncIsStale = ProfilePreferencesStore.store(for: pid).canAutoSync()
                scheduleDeferredWarmAppearSync(
                    profileId: pid,
                    preserveBalancesWithoutAsyncRefresh: !syncIsStale
                )
            } else {
                EnableBankingService.cleanOrphanedEBAccounts(modelContext: ctx, profileId: pid.uuidString)
                fillDashboardFromDatabaseCold(ctx: ctx, prefetchedAccounts: accounts, prefetchedCategories: categories)
                let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
                vm.runOnAppearAutoSync(
                    context: ctx,
                    salaryDetectionContext: salaryCtx,
                    accounts: accounts,
                    categories: categories,
                    profileId: pid,
                    salaryDay: profileManager.effectiveSalaryDay(for: profile),
                    defaultsProfileId: salaryPeriodDefaultsProfileId
                )
            }
            return
        }

        EnableBankingService.cleanOrphanedEBAccounts(modelContext: ctx, profileId: pid.uuidString)

        var restoredCold = false
        restoredCold = vm.restoreSnapshot(for: pid, deferBalanceRecalculation: true)
        if restoredCold, vm.selectedPeriodOffset > vm.maxHistoryOffset {
            vm.selectedPeriodOffset = vm.maxHistoryOffset
        }

        if restoredCold {
            let capturedPid = pid
            let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
            let capturedSalaryDay = profileManager.effectiveSalaryDay(for: profile)
            Task { @MainActor in
                vm.setPostRestoreProjectedRecalcRunning(true)
                defer { vm.setPostRestoreProjectedRecalcRunning(false) }
                await Task.yield()
                vm.finalizeDeferredSnapshotBalanceRecalculation(profileId: capturedPid)

                vm.refreshSalaryDates(
                    context: salaryCtx,
                    salaryDay: capturedSalaryDay,
                    defaultsProfileId: salaryPeriodDefaultsProfileId
                )
                vm.refreshDerivedCaches(accounts: accounts, categories: categories, context: ctx)
                vm.loadRecurringCachesAndPastKeys(context: ctx)
            }
        } else {
            fillDashboardFromDatabaseCold(ctx: ctx, prefetchedAccounts: accounts, prefetchedCategories: categories)
        }

        if !vm.hasAppeared {
            vm.hasAppeared = true
        }
        let salaryCtxCold = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
        vm.runOnAppearAutoSync(
            context: ctx,
            salaryDetectionContext: salaryCtxCold,
            accounts: accounts,
            categories: categories,
            profileId: pid,
            salaryDay: profileManager.effectiveSalaryDay(for: profile),
            defaultsProfileId: salaryPeriodDefaultsProfileId
        )
    }

    // MARK: - Scroll Content

    /// Hors ligne, connexion bancaire à refaire, données anciennes.
    @ViewBuilder
    private var statusBanners: some View {
        if !networkMonitor.isConnected {
            OfflineBanner()
        }
        if profileManager.postImportNeedsReconnect {
            PostImportReconnectBanner()
        }
        if let days = ebSessionExpiryDays, days <= 7, !ebExpiryBannerDismissed {
            EBSessionExpiryBanner(daysRemaining: days) {
                withAnimation(AppMotion.easeShort) { ebExpiryBannerDismissed = true }
            }
        }
        if let issue = syncIssue, !syncIssueDismissed {
            SyncIssueBanner(issue: issue) {
                withAnimation(AppMotion.easeShort) { syncIssueDismissed = true }
            }
        }
        if let stale = vm.syncFreshnessText, networkMonitor.isConnected {
            HStack(spacing: 6) {
                Image(systemName: "clock")
                    .font(.caption2)
                Text(stale)
                    .font(.caption)
                    .fontWeight(.medium)
            }
            .foregroundStyle(AppDesign.captionColor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, curveDesign ? 0 : 12)
            .padding(.vertical, curveDesign ? 0 : 8)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(curveDesign ? Color.clear : dashTheme.cardBackground)
            )
        }
    }

    @ViewBuilder
    private var dashboardScrollContent: some View {
        LazyVStack(spacing: 16) {
            if vm.dashboardContentVisible {
                statusBanners

                DashboardInsightsSection(
                    vm: vm,
                    profile: profile,
                    dashTheme: dashTheme,
                    maskAmounts: Binding(
                        get: { prefs.maskAmounts },
                        set: { prefs.maskAmounts = $0 }
                    ),
                    showPeriodExpenses: $showPeriodExpenses
                ) {
                    HapticService.mediumTap()
                    showChargesNavigation = true
                }

                DashboardIncomeExpenseRow(
                    totalIncome: vm.totalIncome,
                    totalExpenses: vm.totalExpenses,
                    dashTheme: dashTheme,
                    maskAmounts: maskAmounts,
                    showIncomesNavigation: $showIncomesNavigation,
                    showExpensesNavigation: $showExpensesNavigation
                )
                DashboardRecentTransactionsSection(
                    recentTransactions: vm.recentTransactions,
                    recurringChargeKeys: vm.recurringChargeKeys,
                    periodTransactions: vm.periodTransactionsPassed,
                    periodStart: vm.selectedPeriodStart,
                    periodEnd: vm.selectedPeriodEnd,
                    useSalaryDates: vm.useSalaryDates,
                    salaryDay: salaryDay,
                    accentColor: dashTheme.accent,
                    isExpanded: $isRecentExpanded,
                    transactionToEdit: $transactionToEdit
                )
                DashboardActionsCard(
                    vm: vm,
                    profile: profile,
                    dashTheme: dashTheme,
                    maskAmounts: maskAmounts,
                    totalEpargneDisplay: totalEpargneDisplay,
                    savingsGoalPercent: savingsGoalPercent,
                    showUpcomingSheet: $showUpcomingSheet,
                    epargneLastPeriodStart: $epargneLastPeriodStart,
                    epargneLastPeriodEnd: $epargneLastPeriodEnd
                )
                if profile.showProjetImmo {
                    projetEntryPoint
                }
                statisticsEntryPoint
            } else {
                DashboardSkeletonView(dashTheme: dashTheme)
            }
        }
        .padding(.horizontal, AppDesign.horizontalPadding)
        .padding(.top, 0)
        .padding(.bottom, 100)
        // Pas d’animation implicite ici : elle faisait concurrence au scroll page lors des restaurations snapshot
        // (`dashboardContentVisible`). Le passage squelette → contenu froid reste animé via `fillDashboardFromDatabaseCold`.
    }

    // MARK: - Body

    /// Accueil classique ou en courbe : même synchronisation, mêmes données, seul l'affichage change.
    @ViewBuilder
    private var mainContent: some View {
        if curveDesign {
            CurveMonthView(
                vm: vm,
                profile: profile,
                theme: dashTheme,
                transactionToEdit: $transactionToEdit,
                showPeriodExpenses: $showPeriodExpenses,
                onRefresh: pullToRefresh
            ) {
                VStack(spacing: 8) { statusBanners }
                    .padding(.vertical, 4)
            }
        } else {
            classicContent
        }
    }

    private var classicContent: some View {
        ScrollView {
            dashboardScrollContent
        }
        .scrollIndicators(.hidden)
        // Les pilules multi-profils sont déjà au-dessus du scroll : un inset 44 (hauteur barre nav) créait un vide excessif.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 8)
        }
        .background(dashTheme.background)
        .tint(dashTheme.accent)
        .overlay(alignment: .bottomTrailing) {
            if profile.showFinanceAssistant && fabVisible {
                DashboardFloatingButton(
                    dashTheme: dashTheme,
                    profile: profile,
                    showFinanceAssistant: $showFinanceAssistant
                )
                .transition(.asymmetric(insertion: .scale(scale: 0.82).combined(with: .opacity), removal: .opacity))
            }
        }
        .refreshable { pullToRefresh() }
    }

    private func pullToRefresh() {
        // Affiche immédiatement le loader visuel sur la carte solde,
        // même si on lance la sync dans une Task (pour éviter un délai 1-2s).
        vm.isShowingBalanceSyncSpinner = true
        let capturedProfileId = profile.id
        let ctx = profileManager.containerFor(profile).mainContext
        let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
        let hasEB = KeychainHelper.loadEBSessionId(profileId: capturedProfileId.uuidString) != nil

        // Décorrèle le loader de pull-to-refresh : on renvoie tout de suite, et on lance la sync en tâche de fond.
        Task { @MainActor in
            defer {
                vm.isShowingBalanceSyncSpinner = false
            }
            // Laisser la page se remettre en place avant l'import, qui occupe le thread principal.
            await AppMotion.waitForPullAnimation()
            // Annuler toute sync auto en cours (onAppear ou lifecycle) avant d'importer
            // pour éviter deux appels concurrents à refreshAndImportTransactions.
            vm.cancelSceneLifecycleRefresh()
            vm.cancelOnAppearAutoSyncTask()
            // 1) Import incremental Enable Banking (rapide) si EB connecté — met à jour les soldes
            //    des comptes liés en fin d’import (`refreshLinkedAccountsBalances`).
            // 2) Puis solde API : **séquentiel** après l’import (pas en parallèle).
            //    Si `refreshApiBalance` tourne avant la fin de l’import, un API à 0 (erreur transitoire)
            //    utilisait `linkedAccountsBalance` encore basé sur d’anciens `derived` → mauvais solde
            //    affiché et mauvaise persistance UserDefaults.

            var hadNewTransactions = true
            var transactionsAreFresh = false
            if hasEB {
                let now = Date()
                let pullStart = Date()
                let importResult = await EnableBankingService.refreshAndImportTransactions(
                    modelContext: ctx,
                    profileId: capturedProfileId.uuidString
                )
                hadNewTransactions = !importResult.imported.isEmpty
                if !importResult.imported.isEmpty {
                    EnableBankingService.removeGlobalDuplicateTransactions(
                        modelContext: ctx,
                        limit: 1_800,
                        profileId: capturedProfileId.uuidString
                    )
                    ctx.safeSave(origin: "pullToRefresh.import")
                }
                transactionsAreFresh = importResult.completeness == .complete
                let succeeded = importResult.completeness != .failed
                // Banque injoignable : ne pas bloquer la prochaine synchro automatique pendant 30 min.
                if succeeded {
                    ProfilePreferencesStore.store(for: capturedProfileId).lastRefreshDate = now
                    vm.lastSyncDate = now
                }
                SyncHistoryStore.append(
                    SyncHistoryEntry(
                        date: now,
                        imported: importResult.imported.count,
                        durationSeconds: -pullStart.timeIntervalSinceNow,
                        succeeded: succeeded,
                        trigger: "pull"
                    ),
                    profileId: capturedProfileId
                )
            }

            let accs = freshAccounts(from: ctx)
            let cats = freshCategories(from: ctx)

            await vm.runPostImportPipelineLikePull(
                profileId: capturedProfileId,
                context: ctx,
                salaryDetectionContext: salaryCtx,
                accounts: accs,
                categories: cats,
                salaryDay: profileManager.effectiveSalaryDay(for: profile),
                defaultsProfileId: salaryPeriodDefaultsProfileId,
                hadNewTransactions: hadNewTransactions,
                transactionsAreFresh: transactionsAreFresh,
                hasEB: hasEB
            )

            // Evite d'écraser le snapshot si l'utilisateur a switché pendant la sync.
            guard profileManager.activeProfile.id == capturedProfileId else { return }
            // Force la persistance SQLite : garantit que les changements importés (EB, catégorisation,
            // liens livret) sont sur disque AVANT que l'utilisateur puisse kill l'app.
            ctx.safeSave(origin: "pullToRefresh.postPipeline")
            vm.saveCurrentSnapshot()
            HapticService.syncCompleted()
        }
    }

    var body: some View {
        mainContent
        .onChange(of: categoryColorSignature) { _, _ in
            vm.refreshCategoryColors(categories: categories)
        }
        .onChange(of: dashTheme.rawValue) { _, _ in
            animateFabRefreshForThemeOrProfileSwitch()
        }
        .onChange(of: profile.id) { _, _ in
            animateFabRefreshForThemeOrProfileSwitch()
        }
        .onChange(of: profile.showFinanceAssistant) { _, enabled in
            if !enabled {
                withAnimation(AppMotion.easeShort) {
                    fabVisible = false
                    showFinanceAssistant = false
                }
            } else {
                animateFabRefreshForThemeOrProfileSwitch()
            }
        }
        .tint(dashTheme.accent)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .sheet(isPresented: $showUpcomingSheet, onDismiss: {
            // Une opération « à venir » a pu être ignorée (isHidden) : recharger pour
            // mettre à jour la liste et le solde projeté.
            let ctx = activeContext
            vm.loadPeriodTransactions(
                context: ctx,
                accounts: freshAccounts(from: ctx),
                categories: freshCategories(from: ctx),
                defaultsProfileId: salaryPeriodDefaultsProfileId
            )
        }) {
            UpcomingTransactionsView(
                transactions: vm.upcomingOnCurrentAccount,
                recurringChargeKeys: vm.recurringChargeKeys,
                balanceAfter: vm.isCurrentPeriod ? vm.upcomingBalance : nil
            )
        }
        .sheet(isPresented: $showFinanceAssistant) {
            FinanceAssistantView(
                periodStart: vm.selectedPeriodStart,
                periodEnd: vm.selectedPeriodEnd,
                profileTheme: dashTheme,
                onClose: closeFinanceAssistant
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $transactionToEdit) { transaction in
            AddTransactionView(transaction: transaction)
                .onDisappear {
                    // Fiche fermée sans modification : rien à recalculer.
                    if storeChangedSinceReload { reloadFromStore() }
                }
        }
        .navigationDestination(isPresented: $showChargesNavigation) {
            ChargesView(accentTheme: dashTheme)
        }
        .navigationDestination(isPresented: $showIncomesNavigation) {
            TransactionListView(initialTab: .incomes)
        }
        .navigationDestination(isPresented: $showExpensesNavigation) {
            TransactionListView(initialTab: .expenses)
        }
        .navigationDestination(isPresented: $showPeriodExpenses) {
            if curveDesign {
                CurveOperationsView(
                    title: "Opérations",
                    when: "depuis le \(CurveDates.short(vm.selectedPeriodStart))",
                    scope: .all,
                    start: vm.selectedPeriodStart,
                    end: vm.selectedPeriodEnd,
                    tone: .month(dashTheme)
                )
            } else {
                PeriodExpensesView(
                    transactions: vm.periodTransactionsPassed,
                    periodStart: vm.selectedPeriodStart,
                    periodEnd: vm.selectedPeriodEnd,
                    useSalaryDates: vm.useSalaryDates,
                    salaryDay: salaryDay,
                    recurringChargeKeys: vm.recurringChargeKeys
                )
            }
        }
        .onAppear(perform: onDashboardAppear)
        .onDisappear {
            deferredWarmAppearSyncTask?.cancel()
            deferredWarmAppearSyncTask = nil
            vm.cancelAllLifecycleTasks()
            reconnectSyncTask?.cancel()
            reconnectSyncTask = nil
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // Ferme l'assistant si l'app était verrouillée dessus.
                if showFinanceAssistant {
                    showFinanceAssistant = false
                }
                // Réinitialise le verrou de sync : iOS peut avoir suspendu la Task précédente
                // sans que le `defer { isSyncingInBackground = false }` ait eu le temps de s'exécuter.
                // Pas si une synchro est réellement en cours (lancement) : deux imports tourneraient en parallèle.
                if vm.onAppearAutoSyncTask == nil, vm.sceneLifecycleRefreshTask == nil {
                    vm.isSyncingInBackground = false
                }
                let capturedPid = profile.id
                let ctx = activeContext
                let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
                vm.scheduleSceneActiveRefresh(
                    profileId: capturedPid,
                    context: ctx,
                    salaryDetectionContext: salaryCtx,
                    salaryDay: profileManager.effectiveSalaryDay(for: profile),
                    defaultsProfileId: salaryPeriodDefaultsProfileId
                )
            } else if newPhase == .background {
                showUpcomingSheet = false
                showPeriodExpenses = false
                showChargesNavigation = false
                showIncomesNavigation = false
                showExpensesNavigation = false
                showFinanceAssistant = false
                transactionToEdit = nil
                // Ne pas sauver en parallèle d’une sync / refresh : assertion SwiftData / crash fréquent si ouverture-fermeture rapide.
                if !vm.shouldDeferBackgroundContextSave {
                    activeContext.safeSave(origin: "sceneBackground")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            if !vm.shouldDeferBackgroundContextSave {
                activeContext.safeSave(origin: "willResignActive")
            }
        }
        .onChange(of: vm.selectedPeriodOffset) {
            let ctx = activeContext
            vm.loadPeriodTransactions(
                context: ctx,
                accounts: freshAccounts(from: ctx),
                categories: freshCategories(from: ctx),
                defaultsProfileId: salaryPeriodDefaultsProfileId
            )
            vm.saveCurrentSnapshot()
        }
        .onChange(of: salaryDay) { _, new in
            vm.salaryDay = new
        }
        .onChange(of: networkMonitor.isConnected) { _, isConnected in
            guard isConnected else { return }
            guard vm.pendingSyncNeeded else { return }
            guard vm.canRetrySyncAfterReconnect() else { return }
            guard transactionToEdit == nil, !showUpcomingSheet, !showPeriodExpenses, !showFinanceAssistant else { return }

            reconnectSyncTask?.cancel()
            reconnectSyncTask = Task { @MainActor in
                vm.markReconnectRetryAttempt()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                guard networkMonitor.isConnected else { return }
                guard profileManager.activeProfile.id == profile.id else { return }

                let ctx = activeContext
                let salaryCtx = profileManager.containerFor(profileManager.salaryPeriodDetectionProfile(for: profile)).mainContext
                vm.scheduleSceneActiveRefresh(
                    profileId: profile.id,
                    context: ctx,
                    salaryDetectionContext: salaryCtx,
                    salaryDay: profileManager.effectiveSalaryDay(for: profile),
                    defaultsProfileId: salaryPeriodDefaultsProfileId
                )
            }
        }
        .onChange(of: appEventBus.didDeleteAllDataToken) { _, _ in
            vm.resetAllData()
        }
        .onChange(of: appEventBus.manualChargesChangedToken) { _, _ in
            vm.loadRecurringCachesAndPastKeys(context: activeContext)
        }
        .onChange(of: appEventBus.transactionsChangedToken) { _, _ in
            scheduleReloadAfterEdit()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("EnableBankingCategorizationDidUpdate"))) { notif in
            // Se limite au profil affiché pour éviter des refresh inutiles.
            guard let pid = notif.object as? String, pid == profile.id.uuidString else { return }
            // Reload complet (comme transactionsDidChangeNotification) : la catégorisation rétroactive
            // peut changer les dates de salaire détectées, ce qui modifie les bornes de période.
            // Un simple loadRecurringCachesAndPastKeys laisserait le snapshot incohérent avec
            // ce que le cold launch recalculerait depuis SQLite → bug "données d'avant P2R".
            reloadFromStore()
        }
        .onReceive(NotificationCenter.default.publisher(for: SyncHealthStore.didChangeNotification)) { notif in
            guard (notif.object as? String) == profile.id.uuidString else { return }
            refreshSyncIssue()
        }
    }

    private func refreshSyncIssue() {
        var issue = SyncHealthStore.current(profileId: profile.id.uuidString)
        // Un fetchFailed de plus de 30 min est stale : le BGTask peut échouer sur une erreur
        // transitoire sans que l'utilisateur en soit responsable. Si le prochain sync en
        // foreground réussit, SyncHealthStore.clear() l'effacera de toute façon.
        if let i = issue, i.kind == .fetchFailed,
           Date().timeIntervalSince(i.date) > 1800 {
            SyncHealthStore.clear(profileId: profile.id.uuidString)
            issue = nil
        }
        // Réaffiche la bannière si un nouvel incident apparaît (réinitialise le « dismiss »).
        if issue != syncIssue {
            syncIssueDismissed = false
        }
        syncIssue = issue
    }

    // MARK: - FAB helpers

    private func animateFabRefreshForThemeOrProfileSwitch() {
        guard profile.showFinanceAssistant else {
            withAnimation(AppMotion.easeShort) { fabVisible = false }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) {
            fabVisible = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) {
                fabVisible = true
            }
        }
    }

    private func closeFinanceAssistant() {
        HapticService.lightTap()
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
            showFinanceAssistant = false
        }
    }

    // MARK: - Lien vers Projet immo

    private var projetEntryPoint: some View {
        NavigationLink {
            ProjetRootView(profileId: profile.id)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AppDesign.emerald.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: "house.and.flag.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AppDesign.emerald)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Projet immo & épargne")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("Budget à deux, épargne, crédit, locatif")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
            }
            .padding(AppDesign.cardPadding)
            .appCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Lien vers Statistiques

    private var statisticsEntryPoint: some View {
        NavigationLink {
            ChartsView()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                        .fill((AppDesign.settingsBlue).opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: "chart.pie.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(AppDesign.settingsBlue)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Statistiques")
                        .font(.subheadline)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("Dépenses, épargne et tendances")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
            }
            .padding(AppDesign.cardPadding)
            .appCard()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bannière post-import reconnexion

/// Affichée sur le dashboard après un import si aucune connexion bancaire n'est active.
/// Disparaît dès que l'utilisateur visite l'onglet Paramètres (pastille consommée) ou
/// qu'il dismiss manuellement.
struct PostImportReconnectBanner: View {
    @Environment(NavigationState.self) private var navigationState
    @Environment(ProfileManager.self) private var profileManager

    var body: some View {
        Button {
            HapticService.lightTap()
            profileManager.postImportNeedsReconnect = false
            navigationState.navigateToSettings()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.orange)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Reconnexion bancaire n\u{00E9}cessaire")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text("Vos donn\u{00E9}es sont restaur\u{00E9}es. Activez la sync dans Param\u{00E8}tres.")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.6))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(Color.orange.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                HapticService.lightTap()
                withAnimation(AppMotion.easeShort) {
                    profileManager.postImportNeedsReconnect = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(6)
            }
            .offset(x: 4, y: -4)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Avertit quand le consentement Enable Banking (90 j, PSD2) approche de l'expiration.
/// Tap ⇒ écran Paramètres pour relancer l'autorisation (pas de refresh token : reconnexion manuelle).
struct EBSessionExpiryBanner: View {
    let daysRemaining: Int
    let onDismiss: () -> Void
    @Environment(NavigationState.self) private var navigationState

    private var title: String {
        daysRemaining <= 0
            ? "Connexion bancaire expirée"
            : "Connexion bancaire à renouveler"
    }

    private var subtitle: String {
        daysRemaining <= 0
            ? "Reconnectez votre banque dans Param\u{00E8}tres pour relancer la synchronisation."
            : "Expire dans \(daysRemaining) jour\(daysRemaining > 1 ? "s" : ""). Renouvelez la connexion dans Param\u{00E8}tres."
    }

    var body: some View {
        Button {
            HapticService.lightTap()
            navigationState.navigateToEnableBankingReconnect()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "clock.badge.exclamationmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.orange)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.6))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(Color.orange.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                            .strokeBorder(Color.orange.opacity(0.25), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                HapticService.lightTap()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(6)
            }
            .offset(x: 4, y: -4)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Bannière réactive : un sync a rencontré un problème (session expirée, échec de récupération,
/// ou suppression anormale bloquée). Tap → Paramètres. Disparaît dès qu'un sync réussit.
struct SyncIssueBanner: View {
    let issue: SyncIssue
    let onDismiss: () -> Void
    @Environment(NavigationState.self) private var navigationState

    private var icon: String {
        switch issue.kind {
        case .sessionExpired:      return "wifi.exclamationmark"
        case .fetchFailed:         return "arrow.triangle.2.circlepath.circle"
        case .massDeletionBlocked: return "shield.lefthalf.filled"
        }
    }

    private var accentColor: Color {
        switch issue.kind {
        case .sessionExpired:      return .orange
        case .fetchFailed:         return .blue
        case .massDeletionBlocked: return AppDesign.emerald
        }
    }

    private var title: String {
        switch issue.kind {
        case .sessionExpired:      return "Connexion bancaire \u{00E0} renouveler"
        case .fetchFailed:         return "Synchronisation incompl\u{00E8}te"
        case .massDeletionBlocked: return "Suppression anormale bloqu\u{00E9}e"
        }
    }

    private var subtitle: String {
        switch issue.kind {
        case .sessionExpired:
            return "La banque a refus\u{00E9} l'acc\u{00E8}s. Reconnecte-toi dans Param\u{00E8}tres pour relancer la sync."
        case .fetchFailed:
            return "Certains comptes n'ont pas pu \u{00EA}tre r\u{00E9}cup\u{00E9}r\u{00E9}s" + (issue.detail.map { " (\($0))" } ?? "") + ". R\u{00E9}essaie plus tard."
        case .massDeletionBlocked:
            return "Une op\u{00E9}ration a tent\u{00E9} de supprimer trop de transactions" + (issue.detail.map { " (\($0))" } ?? "") + " : annul\u{00E9}e pour prot\u{00E9}ger tes donn\u{00E9}es."
        }
    }

    var body: some View {
        Button {
            HapticService.lightTap()
            switch issue.kind {
            case .sessionExpired:
                navigationState.navigateToEnableBankingReconnect()
            case .fetchFailed:
                // Erreur API transitoire (pas un problème de session) : Paramètres suffit.
                navigationState.navigateToSettings()
            case .massDeletionBlocked:
                navigationState.navigateToSettings()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .lineLimit(3)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.6))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                    .fill(accentColor.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                            .strokeBorder(accentColor.opacity(0.25), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button {
                HapticService.lightTap()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(6)
            }
            .offset(x: 4, y: -4)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

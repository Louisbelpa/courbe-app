import SwiftUI
import SwiftData

/// Liste racine des réglages. À placer dans un `NavigationStack` parent (ex. onglet Paramètres).
struct SettingsView: View {
    /// Si false, la vue est affichée dans l'onglet Paramètres (pas de bouton Fermer).
    var showCloseButton: Bool = true

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(ProfileManager.self) private var profileManager
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var finaryAccounts: [FinaryAccount]

    @State private var showDeleteAllConfirmation = false
    @State private var showAddProfileFromSettings = false
    @State private var showDeleteProfileConfirmation = false
    @State private var profileToEdit: UserProfile?
    @State private var profileToDelete: UserProfile?
    @State private var hasEBSession = false

    var body: some View {
        List {
            profilesSection

            settingsSection

            dangerZoneSection
        }
        .appListStyle()
        .scrollIndicators(.hidden)
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle(CurveDesign.isActive ? "Réglages" : "Paramètres")
        .appPageHeader()
        .toolbar {
            if showCloseButton {
                AppToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showAddProfileFromSettings) {
            ProfileEditorView()
                .environment(profileManager)
        }
        .sheet(item: $profileToEdit) { profile in
            ProfileEditorView(editingProfile: profile)
                .environment(profileManager)
        }
        .alert("Supprimer ce profil ?", isPresented: $showDeleteProfileConfirmation) {
            Button("Annuler", role: .cancel) { profileToDelete = nil }
            Button("Supprimer", role: .destructive) {
                if let profile = profileToDelete {
                    profileManager.deleteProfile(profile)
                    profileToDelete = nil
                }
            }
        } message: {
            Text("Toutes les données de ce profil (comptes, transactions, etc.) seront supprimées définitivement.")
        }
        .alert("Réinitialiser complètement les données ?", isPresented: $showDeleteAllConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Tout supprimer", role: .destructive) {
                Self.performDeleteAll(context: modelContext)
                dismiss()
            }
        } message: {
            Text("Toutes les données seront supprimées (transactions, comptes, portefeuille). Finary et CIC seront entièrement déconnectés (y compris cookies et identifiants CIC). Les catégories et le jour du salaire restent inchangés.")
        }
        .onAppear {
            // Après le premier frame : évite de concurrencer la phase de layout Auto Layout.
            Task { @MainActor in
                UserDefaults.standard.set(false, forKey: TabBadgeKeys.scopedParametresKey)
            }
        }
        .task {
            await Task.yield()
            await refreshConnectionState()
        }
        .onChange(of: profileManager.activeProfile.id) { _, _ in
            Task { await refreshConnectionState() }
        }
    }

    private var profilesSection: some View {
        Section {
            ForEach(profileManager.profiles) { profile in
                let isActive = profileManager.activeProfile.id == profile.id
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                            .fill(Color(hex: profile.colorHex) ?? .accentColor)
                            .frame(width: 30, height: 30)
                        Image(systemName: profile.icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .font(AppTypography.rowTitle)
                            .fontWeight(isActive ? .semibold : .regular)
                            .foregroundStyle(AppDesign.titleColor)
                        if isActive {
                            Text("Actif")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    Spacer()
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: profile.colorHex) ?? .accentColor)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isActive else { return }
                    HapticService.selection()
                    withAnimation(AppMotion.cardSpring) {
                        profileManager.switchTo(profile, transition: .subtle)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        profileToDelete = profile
                        showDeleteProfileConfirmation = true
                    } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                    Button {
                        profileToEdit = profile
                    } label: {
                        Label("Modifier", systemImage: "pencil")
                    }
                    .tint(AppDesign.accent)
                }
            }

            Button {
                showAddProfileFromSettings = true
            } label: {
                HStack(spacing: 12) {
                    settingIcon("plus", color: AppDesign.accentFill)
                    Text("Ajouter un profil")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.accent)
                }
            }
        } header: {
            settingsSectionHeader("Profils")
        } footer: {
            Text("Les donn\u{00E9}es (comptes, transactions, budgets) sont s\u{00E9}par\u{00E9}es par profil. Glissez pour modifier ou supprimer.")
        }
        .appRowBackground()
    }

    private var settingsSection: some View {
        Section {
            NavigationLink {
                AccountsSettingsView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("building.columns.fill", color: AppDesign.settingsBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Comptes & Connexions")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text(accountsSummary)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
            NavigationLink {
                PreferencesSettingsView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("gearshape.fill", color: AppDesign.settingsPurple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pr\u{00E9}f\u{00E9}rences")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("S\u{00E9}curit\u{00E9}, th\u{00E8}me, notifications")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
            NavigationLink {
                OrganisationSettingsView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("folder.fill", color: AppDesign.settingsGold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Organisation & Budget")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Cat\u{00E9}gories, r\u{00E8}gles, \u{00E9}pargne, budget")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
            NavigationLink {
                ToolsDataSettingsView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("wrench.and.screwdriver.fill", color: AppDesign.settingsTeal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Outils & Donn\u{00E9}es")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Export, sauvegarde, PDF")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
            if SimulatedBank.isAvailable {
                NavigationLink {
                    SimulatedBankView()
                } label: {
                    HStack(spacing: 12) {
                        settingIcon("testtube.2", color: AppDesign.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Banque simulée")
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                            Text("Tester les synchros sans vraie banque")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
            }
            NavigationLink {
                DebugSettingsView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("ladybug.fill", color: AppDesign.settingsMauve)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Debug")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text("Diagnostics, tokens, m\u{00E9}moire")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        }
        footer: {
            Text("Version \(appVersionString)")
        }
        .appRowBackground()
    }

    private var dangerZoneSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteAllConfirmation = true
            } label: {
                HStack(spacing: 12) {
                    settingIcon("trash.fill", color: AppDesign.orange)
                    Text("Supprimer toutes les données")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.orange)
                }
            }
        } header: {
            settingsSectionHeader("Zone de danger")
        } footer: {
            Text("Tout supprimer (transactions, comptes, portefeuille, connexions). Cat\u{00E9}gories et jour du salaire conserv\u{00E9}s. Irr\u{00E9}versible.")
        }
        .appRowBackground()
    }

    // MARK: - R\u{00E9}sum\u{00E9}s pour les NavigationLinks

    private var accountsSummary: String {
        let count = accounts.count
        let ebStatus = hasEBSession ? "EB connect\u{00E9}" : nil
        let finaryStatus: String? = {
            guard profileManager.activeProfile.showBourse else { return nil }
            let visible = finaryAccounts.filter { !$0.isHidden }
            return visible.isEmpty ? nil : "Finary (\(visible.count))"
        }()
        let parts = [
            count > 0 ? "\(count) compte\(count > 1 ? "s" : "")" : nil,
            ebStatus,
            finaryStatus
        ].compactMap { $0 }
        return parts.isEmpty ? "Aucun compte" : parts.joined(separator: " \u{00B7} ")
    }

    private var appVersionString: String {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info?["CFBundleVersion"] as? String) ?? "?"
        return "\(version) (build \(build))"
    }

    // MARK: - Suppression des donn\u{00E9}es

    /// Supprime toutes les donn\u{00E9}es (transactions, comptes courants, Finary, portefeuille, session CIC/Finary).
    /// Conserve les cat\u{00E9}gories et le jour du salaire.
    static func performDeleteAll(context: ModelContext) {
        AppEventBus.shared.emitDidDeleteAllData()

        let txDescriptor = FetchDescriptor<Transaction>()
        let txs = (try? context.fetch(txDescriptor)) ?? []
        for t in txs { context.delete(t) }

        let accountDescriptor = FetchDescriptor<Account>()
        let accountsToDelete = (try? context.fetch(accountDescriptor)) ?? []
        for a in accountsToDelete { context.delete(a) }

        let finaryDescriptor = FetchDescriptor<FinaryAccount>()
        let finaryAccounts = (try? context.fetch(finaryDescriptor)) ?? []
        for fa in finaryAccounts { context.delete(fa) }

        let portfolioDescriptor = FetchDescriptor<PortfolioSnapshot>()
        let snapshots = (try? context.fetch(portfolioDescriptor)) ?? []
        for s in snapshots { context.delete(s) }

        let epargneDescriptor = FetchDescriptor<EpargneSnapshot>()
        let epargneSnapshots = (try? context.fetch(epargneDescriptor)) ?? []
        for s in epargneSnapshots { context.delete(s) }

        let manualInvDescriptor = FetchDescriptor<ManualInvestmentAccount>()
        let manualAccounts = (try? context.fetch(manualInvDescriptor)) ?? []
        for m in manualAccounts { context.delete(m) }

        let manualPosDescriptor = FetchDescriptor<ManualInvestmentPosition>()
        let manualPositions = (try? context.fetch(manualPosDescriptor)) ?? []
        for p in manualPositions { context.delete(p) }

        let savingsGoalDescriptor = FetchDescriptor<SavingsGoal>()
        let savingsGoals = (try? context.fetch(savingsGoalDescriptor)) ?? []
        for sg in savingsGoals { context.delete(sg) }

        context.safeSave()

        DashboardViewModel.clearPersistedAutoCarryOver(for: ProfileStore.shared.activeProfile.id)

        UserDefaults.standard.removeObject(forKey: ProfileStore.defaultsKey("lastRefreshDate"))
        UserDefaults.standard.removeObject(forKey: ProfileStore.defaultsKey("portfolioLastRefreshDate"))

        MarketBook.remove(profileId: ProfileStore.shared.activeProfile.id)
        FinaryAPIService.clearAllSessionData()
        EnableBankingService.disconnect(profileId: ProfileStore.shared.activeProfile.id.uuidString)
    }

    private func refreshConnectionState() async {
        let hasSession = await Task.detached(priority: .userInitiated) {
            EnableBankingService.hasSession
        }.value
        await MainActor.run {
            hasEBSession = hasSession
        }
    }
}


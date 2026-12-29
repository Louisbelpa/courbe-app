import SwiftUI
import SwiftData

struct AccountsSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var finaryAccounts: [FinaryAccount]
    @Environment(ProfilePreferences.self) private var prefs
    private var maskAmounts: Bool { prefs.maskAmounts }

    @State private var showAddAccountSheet = false
    @State private var showFinary = false
    @State private var ebHasSession = false
    @State private var ebIsConfigured = false
    @State private var finaryHasStoredToken = false
    
    private var isSyncing: Bool {
        if case .syncing = profileManager.syncState { return true }
        return false
    }

    var body: some View {
        List {
            enableBankingSection
            
            if profileManager.activeProfile.showBourse {
                finarySection
            }
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Comptes & Connexions")
        .appPageHeader()
        .sheet(isPresented: $showFinary) {
            NavigationStack { FinaryView() }
        }
        .task {
            await refreshConnectionStates()
        }
        .onChange(of: profileManager.activeProfile.id) { _, _ in
            Task { await refreshConnectionStates() }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var enableBankingSection: some View {
        Section {
            NavigationLink {
                EnableBankingSetupView()
            } label: {
                HStack(spacing: 12) {
                    settingIcon("building.columns.fill", color: AppDesign.settingsBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Enable Banking (CIC)")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        Text(ebHasSession ? "Connect\u{00E9}" : ebIsConfigured ? "Configur\u{00E9} \u{2014} non connect\u{00E9}" : "Non configur\u{00E9}")
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    Spacer()
                    connectionBadge(connected: ebHasSession, healthy: true)
                }
            }

            if !accounts.isEmpty {
                ForEach(accounts) { account in
                    NavigationLink {
                        AccountEditView(account: account)
                    } label: {
                        accountRow(account)
                    }
                }
            }

            Button {
                showAddAccountSheet = true
            } label: {
                Label("Ajouter un compte (ex. Livret A)", systemImage: "plus.circle.fill")
            }
        } footer: {
            Text("Sync Enable Banking (CIC) ou ajout manuel (ex. Livret A).")
                .font(AppTypography.rowSubtitle)
        }
        .sheet(isPresented: $showAddAccountSheet) {
            AddManualAccountSheet(modelContext: modelContext, sortOrder: accounts.count) {
                showAddAccountSheet = false
            }
        }
        .appRowBackground()

        if ebHasSession {
            Section {
                forceSyncButton
            } footer: {
                Text("Télécharge l'historique complet (jusqu'à 2 ans) pour récupérer d'anciennes transactions manquantes. Ne créera pas de doublons.")
                    .font(AppTypography.rowSubtitle)
            }
            .appRowBackground()
        }
    }

    @ViewBuilder
    private var forceSyncButton: some View {
        Button {
            Task {
                profileManager.syncState = .syncing(progress: 0.0, message: "Démarrage de la synchronisation complète...")
                
                let profileId = profileManager.activeProfile.id.uuidString
                let result = await EnableBankingService.syncAccountsAndTransactions(
                    modelContext: modelContext,
                    profileId: profileId,
                    forceHistory: true,
                    onProgress: { msg, val in
                        Task { @MainActor in
                            profileManager.syncState = .syncing(progress: val, message: msg)
                        }
                    }
                )
                
                switch result {
                case .success(let data):
                    profileManager.syncState = .syncing(progress: 1.0, message: "Synchronisation terminée avec succès !")
                    try? await Task.sleep(for: .seconds(1.0))
                    profileManager.syncState = .finished(imported: data.imported, skipped: data.skipped)
                case .failure(let error):
                    profileManager.syncState = .error("Erreur: \(error.localizedDescription)")
                }
            }
        } label: {
            HStack(spacing: 12) {
                if isSyncing {
                    ProgressView()
                        .tint(AppDesign.accent)
                        .padding(.trailing, 4)
                }
                settingIcon("arrow.triangle.2.circlepath", color: AppDesign.accentFill)
                Text("Forcer une synchronisation complète")
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(isSyncing ? AppDesign.captionColor : AppDesign.accent)
            }
        }
        .disabled(isSyncing)
    }

    @ViewBuilder
    private var finarySection: some View {
        Section {
            Button {
                showFinary = true
            } label: {
                HStack(spacing: 12) {
                    settingIcon("chart.pie.fill", color: AppDesign.settingsTeal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finary")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                        if !visibleFinaryAccounts.isEmpty {
                            Text("\(visibleFinaryAccounts.count) compte\(visibleFinaryAccounts.count > 1 ? "s" : "")")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        } else {
                            Text(finaryHasStoredToken ? "Connecté — aucun compte" : "Non connecté")
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    Spacer()
                    connectionBadge(connected: finaryHasStoredToken, healthy: true)
                }
            }

            ForEach(visibleFinaryAccounts) { account in
                finaryAccountRow(account)
            }
        } header: {
            settingsSectionHeader("Finary (Bourse)")
        } footer: {
            Text("Sync PEA, CTO, PEE\u{2026}")
                .font(AppTypography.rowSubtitle)
        }
        .appRowBackground()
    }

    @ViewBuilder
    private func accountRow(_ account: Account) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(account.color.opacity(0.15))
                    .frame(width: 32, height: 32)
                Image(systemName: account.iconName)
                    .font(.system(size: AppTypography.iconSizeSmall))
                    .foregroundStyle(account.color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(AppTypography.rowTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                Text(account.isSavings ? "\u{00C9}pargne" : "Courant")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Spacer()
             Text(account.balance.currencyFormatted)
                .font(AppTypography.rowAmount)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
                .blur(radius: maskAmounts ? 12 : 0)
        }
    }

    @ViewBuilder
    private func finaryAccountRow(_ account: FinaryAccount) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(AppDesign.settingsTeal.opacity(0.15))
                    .frame(width: 32, height: 32)
                Image(systemName: finaryAccountIcon(account))
                    .font(.system(size: AppTypography.iconSizeSmall))
                    .foregroundStyle(AppDesign.settingsTeal)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name)
                    .font(AppTypography.rowTitle)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.titleColor)
                if let sub = account.displaySubtitle {
                    Text(sub)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }
            Spacer()
             Text(account.balance.currencyFormatted)
                .font(AppTypography.rowAmount)
                .fontWeight(.semibold)
                .foregroundStyle(AppDesign.titleColor)
                .blur(radius: maskAmounts ? 12 : 0)
        }
    }

    // MARK: - Helpers

    private var visibleFinaryAccounts: [FinaryAccount] {
        finaryAccounts.filter { !$0.isHidden }
    }

    private func finaryAccountIcon(_ account: FinaryAccount) -> String {
        let t = (account.accountType ?? "").lowercased()
        if t.contains("pea") { return "chart.line.uptrend.xyaxis" }
        if t.contains("pee") || t.contains("per") { return "briefcase.fill" }
        if t.contains("vie") { return "heart.fill" }
        return "banknote.fill"
    }

    private func refreshConnectionStates() async {
        let snapshot = await Task.detached(priority: .userInitiated) {
            (
                ebHasSession: EnableBankingService.hasSession,
                ebIsConfigured: EnableBankingService.isConfigured,
                finaryHasStoredToken: FinaryAPIService.hasStoredToken
            )
        }.value
        await MainActor.run {
            ebHasSession = snapshot.ebHasSession
            ebIsConfigured = snapshot.ebIsConfigured
            finaryHasStoredToken = snapshot.finaryHasStoredToken
        }
    }
}

// MARK: - Ajout manuel d'un compte (ex. Livret A)
struct AddManualAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    var modelContext: ModelContext
    var sortOrder: Int
    var onDismiss: () -> Void

    @State private var name = "Livret A"
    @State private var balance = 0.0
    @State private var isSavings = true

    var body: some View {
        NavigationStack {
            Form {
                 Section {
                    TextField("Nom du compte", text: $name)
                        .font(AppTypography.rowTitle)
                    HStack {
                        Text("Solde initial")
                            .font(AppTypography.rowTitle)
                        Spacer()
                        TextField("0", value: $balance, format: .number)
                            .font(AppTypography.rowTitle)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle("\u{00C9}pargne", isOn: $isSavings)
                        .font(AppTypography.rowTitle)
                }
                .listRowBackground(AppDesign.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
            .navigationTitle("Nouveau compte")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss(); onDismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Ajouter") {
                        let acc = Account(
                            name: name,
                            balance: balance,
                            isSavings: isSavings,
                            sortOrder: sortOrder,
                            iconName: Account.iconFor(name: name, isSavings: isSavings),
                            showInEpargneSection: isSavings,
                            manualBalanceAsOfDate: Date()
                        )
                        modelContext.insert(acc)
                        modelContext.safeSave()
                        dismiss()
                        onDismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("OK") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }
            }
        }
    }
}

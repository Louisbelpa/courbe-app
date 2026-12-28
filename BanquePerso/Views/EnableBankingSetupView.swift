import SwiftUI

struct EnableBankingSetupView: View {
    /// Si true (arrivée via une bannière de reconnexion) : ouvre directement le sélecteur de banque
    /// + bouton de connexion, prêt à relancer l'autorisation.
    var startReconnect: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @Environment(ProfileManager.self) private var profileManager
    @Environment(NavigationState.self) private var navigationState

    @State private var appId: String = ""
    @State private var privateKeyPEM: String = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var showResetConfirmation = false

    // Sélecteur de banque
    @State private var availableBanks: [EnableBankingService.ASPSP] = []
    @State private var selectedBank: EnableBankingService.ASPSP?
    @State private var isLoadingBanks = false
    @State private var bankSearchText = ""

    /// UIDs exclus pour ce profil — état local synchronisé avec UserDefaults
    @State private var excludedEBUids: Set<String> = []
    @State private var hasSession = false
    @State private var isConfigured = false
    @State private var cachedAccounts: [EBAccount] = []
    /// Jours restants avant expiration du consentement PSD2 (nil si inconnu).
    @State private var sessionDaysRemaining: Int? = nil
    @State private var sessionValidUntil: Date? = nil
    /// L'utilisateur a demandé à renouveler une session encore active : on réaffiche le sélecteur de banque.
    @State private var isRenewing = false

    private var filteredBanks: [EnableBankingService.ASPSP] {
        if bankSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return availableBanks
        }
        let query = bankSearchText.lowercased()
        return availableBanks.filter { $0.name.lowercased().contains(query) }
    }

    var body: some View {
        Form {
            Group {
                Section {
                    TextField("Application ID", text: $appId)
                        .font(.system(.body, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Clé privée RSA (PEM)")
                            .font(.caption)
                            .foregroundStyle(AppDesign.captionColor)
                        TextEditor(text: $privateKeyPEM)
                            .font(.system(.caption2, design: .monospaced))
                            .frame(minHeight: 120)
                            .overlay(
                                RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                                    .stroke(AppDesign.captionColor.opacity(0.3), lineWidth: 1)
                            )
                    }

                Button("Enregistrer la configuration") {
                        saveConfig()
                    }
                    .disabled(appId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              privateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityHint("Enregistre votre Application ID et votre clé privée dans le Keychain.")
                } header: {
                    Text("Configuration API")
                } footer: {
                    Text("Une app Enable Banking par banque sur enablebanking.com/cp. Cette paire Application ID + clé PEM est enregistrée pour le profil « \(profileManager.activeProfile.name) » uniquement.")
                }

                Section {
                    if hasSession {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppDesign.accent)
                            Text("Session active")
                            Spacer()
                            Text("\(allCachedAccounts.count) compte(s) disponible(s)")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }

                        sessionValidityRow

                        ForEach(allCachedAccounts) { account in
                            Toggle(isOn: Binding(
                                get: { !excludedEBUids.contains(account.uid) },
                                set: { included in
                                    let pid = profileManager.activeProfile.id.uuidString
                                    if included {
                                        EnableBankingService.includeEBAccount(uid: account.uid, profileId: pid)
                                        excludedEBUids.remove(account.uid)
                                    } else {
                                        EnableBankingService.excludeEBAccount(uid: account.uid, profileId: pid)
                                        excludedEBUids.insert(account.uid)
                                        // Retire le lien EB sans supprimer le compte ni l’historique (sync désactivée pour cet UID).
                                        EnableBankingService.detachLocalAccountPreservingEBHistory(
                                            uid: account.uid,
                                            modelContext: modelContext,
                                            profileId: pid
                                        )
                                    }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.name ?? "Compte")
                                        .font(AppTypography.rowTitle)
                                        .foregroundStyle(AppDesign.titleColor)
                                    if let iban = account.iban {
                                        Text(iban)
                                            .font(AppTypography.rowSubtitle)
                                            .foregroundStyle(AppDesign.captionColor)
                                    } else {
                                        Text(account.cashAccountType ?? "")
                                            .font(AppTypography.rowSubtitle)
                                            .foregroundStyle(AppDesign.captionColor)
                                    }
                                }
                            }
                        }

                        if isRenewing {
                            bankSelector
                            Button {
                                Task { await connectBank() }
                            } label: {
                                HStack {
                                    if isConnecting { ProgressView().scaleEffect(0.8) }
                                    Text(selectedBank != nil
                                         ? "Renouveler via \(selectedBank!.name)"
                                         : "Renouveler la connexion")
                                }
                            }
                            .disabled(isConnecting || selectedBank == nil)
                        }
                    } else {
                        bankSelector

                        Button {
                            Task { await connectBank() }
                        } label: {
                            HStack {
                                if isConnecting {
                                    ProgressView()
                                        .scaleEffect(0.8)
                                }
                                Text(selectedBank != nil
                                     ? "Connecter \(selectedBank!.name) via Open Banking"
                                     : "Connecter via Open Banking")
                            }
                        }
                        .disabled(!isConfigured || isConnecting || selectedBank == nil)
                        .accessibilityHint("Ouvre la page de la banque sélectionnée pour authentifier et récupérer une session bancaire.")
                    }
                } header: {
                    Text("Comptes associés à ce profil")
                } footer: {
                    if !isConfigured {
                        Text("Enregistrez d'abord la configuration ci-dessus.")
                    } else if !hasSession {
                        Text("Sélectionnez votre banque puis lancez la connexion. La page sécurisée de votre banque s'ouvrira pour vous authentifier.")
                    } else {
                        Text("Désactivez les comptes qui ne doivent plus être synchronisés sur ce profil : le lien Enable Banking est retiré, mais l’historique et le compte local sont conservés. Réactivez le toggle pour rattacher le même compte bancaire sans perdre les données.")
                    }
                }

                if let error = errorMessage {
                    Section {
                        Text(error)
                            .foregroundStyle(AppDesign.rose)
                            .font(.caption)
                    }
                }

                if let success = successMessage {
                    Section {
                        Text(success)
                            .foregroundStyle(AppDesign.accent)
                            .font(.caption)
                    }
                }

                if isConfigured {
                    Section {
                        if hasSession {
                            Button("Déconnecter la banque") {
                                EnableBankingService.disconnect(profileId: profileManager.activeProfile.id.uuidString)
                                successMessage = "Session supprimée."
                                Task { await refreshKeychainState() }
                            }
                            .foregroundStyle(AppDesign.orange)
                            .accessibilityHint("Supprime la session bancaire enregistrée dans le Keychain.")
                        }

                        Button("Réinitialiser Enable Banking") {
                            showResetConfirmation = true
                        }
                        .foregroundStyle(AppDesign.rose)
                        .accessibilityHint("Supprime pour tous les profils les identifiants Enable Banking et les sessions.")
                    }
                }
            }.listRowBackground(AppDesign.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Enable Banking")
        .appPageHeader()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("OK") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
        .alert("Réinitialiser Enable Banking ?", isPresented: $showResetConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Réinitialiser", role: .destructive) {
                EnableBankingService.fullReset()
                appId = ""
                privateKeyPEM = ""
                successMessage = "Configuration supprimée."
                errorMessage = nil
                Task { await refreshKeychainState() }
            }
        } message: {
            Text("Supprime pour tous les profils l'Application ID, la clé privée et les sessions Enable Banking.")
        }
        .onAppear {
            navigationState.suppressForegroundNavigateToHome = true
            Task {
                await refreshKeychainState()
                // Arrivée via bannière de reconnexion : ouvrir directement le sélecteur de banque
                // + bouton de connexion (renouvellement), prêt à relancer l'autorisation.
                if startReconnect {
                    isRenewing = true
                    if availableBanks.isEmpty { await loadBanks() }
                }
            }
            reloadExcludedUids()
        }
        .onDisappear {
            navigationState.suppressForegroundNavigateToHome = false
        }
        .onChange(of: profileManager.activeProfile.id) { _, _ in
            Task { await refreshKeychainState() }
            reloadExcludedUids()
            errorMessage = nil
            successMessage = nil
            selectedBank = nil
            if isConfigured && !hasSession && availableBanks.isEmpty {
                Task { await loadBanks() }
            }
        }
        .task {
            if isConfigured && !hasSession && availableBanks.isEmpty {
                await loadBanks()
            }
        }
    }

    private func refreshKeychainState() async {
        let snapshot: (appId: String, privateKey: String, hasSession: Bool, isConfigured: Bool, cachedAccounts: [EBAccount], daysRemaining: Int?, validUntil: Date?) = await Task.detached(priority: .userInitiated) {
            let appId = KeychainHelper.loadEBAppId() ?? ""
            let privateKey = KeychainHelper.loadEBPrivateKey() ?? ""
            let hasSession = EnableBankingService.hasSession
            let isConfigured = EnableBankingService.isConfigured
            let pid = ProfileStore.shared.activeProfile.id.uuidString
            let cachedAccounts: [EBAccount] = {
                guard let raw = KeychainHelper.loadEBAccounts(profileId: pid),
                      let decoded = try? JSONDecoder().decode([EBAccount].self, from: raw) else { return [] }
                return decoded
            }()
            return (appId, privateKey, hasSession, isConfigured, cachedAccounts,
                    EnableBankingService.daysUntilSessionExpiry(profileId: pid),
                    EnableBankingService.sessionValidUntil(profileId: pid))
        }.value

        await MainActor.run {
            appId = snapshot.appId
            privateKeyPEM = snapshot.privateKey
            hasSession = snapshot.hasSession
            isConfigured = snapshot.isConfigured
            cachedAccounts = snapshot.cachedAccounts
            sessionDaysRemaining = snapshot.daysRemaining
            sessionValidUntil = snapshot.validUntil
        }
    }

    private func reloadExcludedUids() {
        let pid = profileManager.activeProfile.id.uuidString
        excludedEBUids = EnableBankingService.loadExcludedEBUids(profileId: pid)
    }

    /// Tous les comptes CIC disponibles (sans filtre d'exclusion) pour permettre l'activation/désactivation.
    private var allCachedAccounts: [EBAccount] {
        cachedAccounts
    }

    // MARK: - Validité de session

    @ViewBuilder
    private var sessionValidityRow: some View {
        if let days = sessionDaysRemaining {
            let expiresSoon = days <= 7
            let color = expiresSoon ? AppDesign.rose : AppDesign.captionColor
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: expiresSoon ? "exclamationmark.triangle.fill" : "calendar")
                        .font(.caption)
                    if days <= 0 {
                        Text("Connexion expirée — renouvellement requis")
                    } else {
                        Text("Valable encore \(days) jour\(days > 1 ? "s" : "")")
                    }
                    Spacer()
                    if let until = sessionValidUntil {
                        Text(until.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption2)
                    }
                }
                .font(.caption)
                .foregroundStyle(color)

                if expiresSoon && !isRenewing {
                    Button {
                        isRenewing = true
                        if availableBanks.isEmpty { Task { await loadBanks() } }
                    } label: {
                        Text("Renouveler la connexion")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
    }

    // MARK: - Bank Selector

    @ViewBuilder
    private var bankSelector: some View {
        if isLoadingBanks {
            HStack {
                ProgressView()
                    .scaleEffect(0.8)
                Text("Chargement des banques…")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
            }
        } else if !availableBanks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(AppDesign.captionColor)
                    TextField("Rechercher une banque…", text: $bankSearchText)
                        .font(.subheadline)
                }
                .padding(8)
                .background(AppDesign.background)
                .clipShape(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))

                if !filteredBanks.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(filteredBanks) { bank in
                                Button {
                                    selectedBank = bank
                                } label: {
                                    HStack {
                                        Image(systemName: "building.columns")
                                            .font(.system(size: 14))
                                            .foregroundStyle(AppDesign.accent)
                                            .frame(width: 28)
                                        Text(bank.name)
                                            .font(.subheadline)
                                            .foregroundStyle(AppDesign.titleColor)
                                        Spacer()
                                        if selectedBank?.id == bank.id {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppDesign.accent)
                                        }
                                    }
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 4)
                                }
                                .buttonStyle(.plain)

                                if bank.id != filteredBanks.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 200)
                } else {
                    Text("Aucune banque trouvée pour « \(bankSearchText) »")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .padding(.vertical, 8)
                }
            }
        } else {
            Button("Charger la liste des banques") {
                Task { await loadBanks() }
            }
            .disabled(!isConfigured)
        }
    }

    // MARK: - Actions

    private func loadBanks() async {
        isLoadingBanks = true
        defer { isLoadingBanks = false }

        let result = await EnableBankingService.fetchAvailableBanks(profileId: profileManager.activeProfile.id.uuidString)
        switch result {
        case .success(let banks):
            availableBanks = banks
            selectedBank = banks.first { $0.name == "CIC" }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }

    private func saveConfig() {
        let trimmedId = appId.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = privateKeyPEM.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty, !trimmedKey.isEmpty else { return }
        _ = KeychainHelper.saveEBAppId(trimmedId)
        _ = KeychainHelper.saveEBPrivateKey(trimmedKey)
        errorMessage = nil
        successMessage = "Configuration enregistrée."
        Task { await refreshKeychainState() }

        if availableBanks.isEmpty {
            Task { await loadBanks() }
        }
    }

    private func connectBank() async {
        isConnecting = true
        errorMessage = nil
        successMessage = nil
        defer { isConnecting = false }

        let bankName = selectedBank?.name ?? "CIC"
        let bankCountry = selectedBank?.country ?? "FR"

        let result = await EnableBankingService.startAuthorization(
            bankName: bankName, bankCountry: bankCountry, profileId: profileManager.activeProfile.id.uuidString
        )
        switch result {
        case .success(let url):
            await MainActor.run {
                openURL(url)
            }
        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }
}

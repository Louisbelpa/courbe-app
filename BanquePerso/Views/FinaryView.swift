import SwiftUI
import SwiftData

// MARK: - État de synchronisation Finary

private enum FinarySyncStatus: Equatable {
    case idle
    case syncing
    case success(count: Int)
    case failure(message: String)

    static func == (lhs: FinarySyncStatus, rhs: FinarySyncStatus) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.syncing, .syncing): return true
        case (.success(let a), .success(let b)):   return a == b
        case (.failure(let a), .failure(let b)):   return a == b
        default: return false
        }
    }
}

// MARK: - Vue principale

struct FinaryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var finaryAccounts: [FinaryAccount]

    // MARK: Auth
    @State private var isAuthenticated = false
    @State private var isCheckingSession = false
    @State private var showMFA            = false
    @State private var pendingSignInId    = ""
    @State private var pendingMFAStrategy = "totp"

    // MARK: Login form
    @State private var email       = ""
    @State private var password    = ""
    @State private var isLoading   = false
    @State private var loginError: String? = nil

    // MARK: MFA form
    @State private var mfaCode    = ""
    @State private var mfaError: String? = nil

    // MARK: Sync
    @State private var syncStatus: FinarySyncStatus = .idle

    private var sortedFinaryAccounts: [FinaryAccount] {
        finaryAccounts.sorted { $0.name < $1.name }
    }

    var body: some View {
        Group {
            if isCheckingSession {
                checkingSessionView
            } else if isAuthenticated {
                connectedView
            } else if showMFA {
                mfaView
            } else {
                loginView
            }
        }
        .navigationTitle("Finary")
        .appPageHeader()
        .task { await checkSession() }
    }

    // MARK: - Vérification session au démarrage

    /// Tente de renouveler silencieusement le JWT via les cookies de session Clerk.
    /// Si réussi, on est connecté sans saisir à nouveau les identifiants.
    private func checkSession() async {
        guard !isAuthenticated else { return } // Déjà connecté
        isCheckingSession = true
        let refreshed = await FinaryAPIService.refreshJWT()
        isCheckingSession = false
        if refreshed {
            isAuthenticated = true
        }
        // Sinon : loginView s'affiche (cookies expirés, vraie connexion nécessaire)
    }

    private var checkingSessionView: some View {
        VStack(spacing: 16) {
            ProgressView().scaleEffect(1.3).tint(AppDesign.accent)
            Text("Vérification de la session…")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .accessibilityLabel("Vérification de la session…")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Vue login

    private var loginView: some View {
        Form {
            Group {
                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(AppDesign.accentGradient)
                                .frame(width: 52, height: 52)
                            Image(systemName: "chart.pie.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Connexion Finary")
                                .font(.headline)
                            Text("Synchronisez vos comptes d'épargne Finary")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(Color.clear)

                Section("Identifiants Finary") {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecureField("Mot de passe", text: $password)
                        .textContentType(.password)
                }

                if let err = loginError {
                    Section {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppDesign.rose)
                            .font(.subheadline)
                    }
                    .listRowBackground(AppDesign.rose.opacity(0.05))
                }

                Section {
                    Button { Task { await performLogin() } } label: {
                        HStack {
                            Spacer()
                            if isLoading {
                                ProgressView().tint(.white)
                            } else {
                                Text("Se connecter").fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(email.isEmpty || password.isEmpty || isLoading)
                    .listRowBackground(AppDesign.accentFill)
                    .foregroundStyle(.white)
                    .accessibilityHint("Déclenche la connexion à Finary avec vos identifiants.")
                } footer: {
                    Text("Vos identifiants ne sont jamais stockés. Seul le token de session est conservé dans le Keychain.")
                        .font(.caption)
                }
            }.listRowBackground(AppDesign.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
    }

    // MARK: - Vue MFA

    private var mfaView: some View {
        Form {
            Group {
                Section {
                    Label("Authentification à deux facteurs requise", systemImage: "lock.shield.fill")
                        .foregroundStyle(AppDesign.orange)
                }
                .listRowBackground(AppDesign.orange.opacity(0.08))

                Section("Code de vérification") {
                    TextField(pendingMFAStrategy == "totp" ? "Code TOTP (6 chiffres)" : "Code reçu par email/SMS",
                              text: $mfaCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                }

                if let err = mfaError {
                    Section {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppDesign.rose)
                            .font(.subheadline)
                    }
                    .listRowBackground(AppDesign.rose.opacity(0.05))
                }

                Section {
                    Button { Task { await performMFA() } } label: {
                        HStack {
                            Spacer()
                            if isLoading { ProgressView().tint(.white) }
                            else { Text("Valider").fontWeight(.semibold) }
                            Spacer()
                        }
                    }
                    .disabled(mfaCode.isEmpty || isLoading)
                    .listRowBackground(AppDesign.accentFill)
                    .foregroundStyle(.white)
                    .accessibilityHint("Valide le code de vérification.")
                }
                Section {
                    Button("Annuler", role: .cancel) {
                        showMFA = false; mfaError = nil; mfaCode = ""
                    }
                    .foregroundStyle(AppDesign.captionColor)
                }
            }.listRowBackground(AppDesign.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
    }

    // MARK: - Vue connecté

    private var connectedView: some View {
        List {
            Group {
                // Bandeau session — toujours visible en premier
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(AppDesign.emerald.opacity(0.15)).frame(width: 36, height: 36)
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppDesign.emerald)
                                .font(.system(size: 18))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Session Finary active")
                                .font(.subheadline).fontWeight(.semibold)
                            Text("Appuyez sur ↺ pour synchroniser")
                                .font(.caption).foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        Button {
                            Task { await performSync() }
                        } label: {
                            if syncStatus == .syncing {
                                ProgressView().scaleEffect(0.85)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 17))
                                    .foregroundStyle(AppDesign.accent)
                            }
                        }
                        .disabled(syncStatus == .syncing)
                        .accessibilityHint("Synchronise vos comptes Finary.")
                    }
                    .padding(.vertical, 4)
                }

                // Supprimer la connexion — toujours visible
                Section {
                    Button(role: .destructive) {
                        FinaryAPIService.signOut()
                        isAuthenticated = false
                        syncStatus = .idle
                    } label: {
                        Label("Supprimer la connexion Finary", systemImage: "trash")
                    }
                    .accessibilityHint("Supprime le token de session du Keychain.")
                } footer: {
                    Text("Supprime le token de session du Keychain. Vos données synchronisées restent dans l'app.")
                }

                // Contenu sync
                Section {
                    syncListContent
                }
            }.appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .task { await performSync() }
    }

    @ViewBuilder
    private var syncListContent: some View {
        switch syncStatus {
        case .idle, .syncing:
            HStack {
                Spacer()
                VStack(spacing: 10) {
                    ProgressView().tint(AppDesign.accent)
                    Text("Récupération des comptes…")
                        .font(.subheadline).foregroundStyle(AppDesign.captionColor)
                }
                .padding(.vertical, 20)
                Spacer()
            }

        case .success(let count) where count == 0:
            VStack(alignment: .leading, spacing: 8) {
                Label("Aucun compte trouvé", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppDesign.orange)
                    .font(.subheadline).fontWeight(.medium)
                Text("Vos comptes n'apparaissent que s'ils sont ajoutés dans l'application Finary (finary.com). Ajoutez votre PEA, compte Epsor… dans Finary puis revenez synchroniser.")
                    .font(.caption).foregroundStyle(AppDesign.captionColor)
            }
            .padding(.vertical, 4)

        case .success:
            ForEach(sortedFinaryAccounts) { account in
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: AppDesign.compactCornerRadius)
                            .fill((account.isHidden ? Color.gray : iconColor(for: account)).opacity(0.15))
                            .frame(width: 36, height: 36)
                        Image(systemName: account.isHidden ? "eye.slash" : iconName(for: account))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(account.isHidden ? AppDesign.captionColor : iconColor(for: account))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name)
                            .font(.subheadline).fontWeight(.medium)
                            .foregroundStyle(account.isHidden ? AppDesign.captionColor : AppDesign.titleColor)
                        if let sub = account.displaySubtitle {
                            Text(sub).font(.caption).foregroundStyle(AppDesign.captionColor)
                        }
                        if account.isHidden {
                            Text("Masqué partout")
                                .font(.caption2)
                                .foregroundStyle(AppDesign.orange)
                        }
                    }
                    Spacer()
                    Text(account.balance.currencyFormatted)
                        .font(.subheadline).fontWeight(.semibold)
                        .foregroundStyle(account.isHidden ? AppDesign.captionColor : (account.balance >= 0 ? AppDesign.titleColor : AppDesign.rose))
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button {
                        account.isHidden.toggle()
                        modelContext.safeSave()
                    } label: {
                        Label(
                            account.isHidden ? "Afficher" : "Masquer",
                            systemImage: account.isHidden ? "eye" : "eye.slash"
                        )
                    }
                    .tint(account.isHidden ? AppDesign.accent : AppDesign.orange)
                }
            }

        case .failure(let message):
            VStack(alignment: .leading, spacing: 8) {
                Label("Erreur de synchronisation", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(AppDesign.rose)
                    .font(.subheadline).fontWeight(.medium)
                Text(message)
                    .font(.caption).foregroundStyle(AppDesign.captionColor)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Corps dynamique selon l'état de sync

    @ViewBuilder
    private var syncBody: some View {
        switch syncStatus {

        case .idle, .syncing:
            loadingCard

        case .success(let count) where count == 0:
            noAccountsCard

        case .success:
            VStack(spacing: 16) {
                balanceCard
                accountsSection
            }

        case .failure(let message):
            errorCard(message: message)
        }
    }

    // MARK: - Cartes d'état

    private var loadingCard: some View {
        VStack(spacing: 16) {
            ProgressView().scaleEffect(1.3).tint(AppDesign.accent)
            Text("Connexion à Finary…")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
        }
        .frame(maxWidth: .infinity)
        .padding(48)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal)
    }

    private var noAccountsCard: some View {
        VStack(spacing: 20) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(AppDesign.orange)

            VStack(spacing: 8) {
                Text("Aucun compte trouvé dans Finary")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text("Vos comptes n'apparaissent que s'ils ont été ajoutés dans l'application Finary (finary.com). Ajoutez vos comptes PEA, épargne salariale (Epsor…) dans Finary, puis revenez synchroniser.")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
            }

            Button { Task { await performSync() } } label: {
                Label("Réessayer", systemImage: "arrow.clockwise")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(AppDesign.accentFill, in: RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                    .foregroundStyle(.white)
            }
            .accessibilityHint("Réessaie la synchronisation des comptes Finary.")
        }
        .padding(24)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal)
    }

    private func errorCard(message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundStyle(AppDesign.rose)

            VStack(spacing: 6) {
                Text("Erreur de synchronisation")
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
                    .multilineTextAlignment(.center)
            }

            Button { Task { await performSync() } } label: {
                Label("Réessayer", systemImage: "arrow.clockwise")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(AppDesign.rose, in: RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                    .foregroundStyle(.white)
            }
            .accessibilityHint("Réessaie la synchronisation des comptes Finary.")
        }
        .padding(24)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal)
    }

    // MARK: - Balance card (uniquement quand il y a des comptes)

    private var balanceCard: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .fill(LinearGradient(
                    colors: [Color(red: 0.36, green: 0.22, blue: 0.78),
                             Color(red: 0.24, green: 0.35, blue: 0.90)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .frame(maxWidth: .infinity)
                .frame(height: 130)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").font(.caption)
                    Text("Finary — \(finaryAccounts.count) compte\(finaryAccounts.count > 1 ? "s" : "")")
                        .font(.caption).fontWeight(.medium)
                }
                .foregroundStyle(AppDesign.onAccentSecondary)

                Text(totalBalance.currencyFormatted)
                    .font(AppTypography.fontAmountLarge)
                    .foregroundStyle(.white)

                if let last = finaryAccounts.max(by: { $0.lastSyncedAt < $1.lastSyncedAt }) {
                    Text("Mis à jour \(last.lastSyncedAt.relativeLabel)")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                }
            }
            .padding(20)
        }
        .padding(.horizontal)
    }

    // MARK: - Liste des comptes

    private var accountsSection: some View {
        VStack(spacing: 2) {
            ForEach(sortedFinaryAccounts) { account in
                accountRow(account)
                if account.id != sortedFinaryAccounts.last?.id {
                    Divider().padding(.leading, 72)
                }
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .padding(.horizontal)
    }

    private func accountRow(_ account: FinaryAccount) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(iconColor(for: account).opacity(0.15))
                    .frame(width: 42, height: 42)
                Image(systemName: iconName(for: account))
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(iconColor(for: account))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name)
                    .font(.subheadline).fontWeight(.medium)
                if let sub = account.displaySubtitle {
                    Text(sub).font(.caption).foregroundStyle(AppDesign.captionColor)
                }
            }
            Spacer()
            Text(account.balance.currencyFormatted)
                .font(.subheadline).fontWeight(.semibold)
                .foregroundStyle(account.balance >= 0 ? AppDesign.titleColor : AppDesign.rose)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Déconnexion

    private var disconnectButton: some View {
        VStack(spacing: 6) {
            Button(role: .destructive) {
                FinaryAPIService.signOut()
                isAuthenticated = false
                syncStatus = .idle
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text("Se déconnecter de Finary")
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(.background, in: RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
            }
            .padding(.horizontal)

            Text("La déconnexion supprime uniquement le token de session. Les données synchronisées sont conservées.")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
    }

    // MARK: - Computed

    private var totalBalance: Double {
        finaryAccounts.reduce(0) { $0 + $1.balance }
    }

    // MARK: - Actions

    private func performLogin() async {
        isLoading = true
        loginError = nil
        let result = await FinaryAPIService.signIn(email: email, password: password)
        isLoading = false
        switch result {
        case .success:
            isAuthenticated = true
            syncStatus = .idle
        case .failure(let err):
            if case .needsMFA(let id, let strategy) = err {
                pendingSignInId    = id
                pendingMFAStrategy = strategy
                showMFA = true
            } else {
                loginError = err.errorDescription
            }
        }
    }

    private func performMFA() async {
        isLoading = true
        mfaError = nil
        let result = await FinaryAPIService.attemptMFA(
            signInId: pendingSignInId,
            code:     mfaCode,
            strategy: pendingMFAStrategy
        )
        isLoading = false
        switch result {
        case .success:
            isAuthenticated = true
            syncStatus = .idle
            showMFA = false
            mfaCode = ""
        case .failure(let err):
            mfaError = err.errorDescription
        }
    }

    private func performSync() async {
        guard syncStatus != .syncing else { return }
        syncStatus = .syncing
        let result = await FinaryAPIService.syncAccounts(
            modelContext: modelContext, profileId: ProfileStore.shared.activeProfile.id
        )
        switch result {
        case .success(let count):
            syncStatus = .success(count: count)
        case .failure(let err):
            if case .notAuthenticated = err {
                isAuthenticated = false
                syncStatus = .idle
            } else {
                syncStatus = .failure(message: err.errorDescription ?? "Erreur inconnue")
            }
        }
    }

    // MARK: - Helpers visuels

    private func iconName(for account: FinaryAccount) -> String {
        let type = (account.accountType ?? "").lowercased()
        if type.contains("pea")      { return "chart.line.uptrend.xyaxis" }
        if type.contains("pee") || type.contains("pereco") || type.contains("per") { return "briefcase.fill" }
        if type.contains("saving") || type.contains("épargne") { return "banknote.fill" }
        if type.contains("crypto")   { return "bitcoinsign.circle.fill" }
        if type.contains("checking") { return "creditcard.fill" }
        return "building.columns.fill"
    }

    private func iconColor(for account: FinaryAccount) -> Color {
        let type = (account.accountType ?? "").lowercased()
        if type.contains("pea")                                { return AppDesign.accent }
        if type.contains("pee") || type.contains("per")       { return Color(hex: "#9C7DB8") ?? .purple }
        if type.contains("saving") || type.contains("épargne") { return AppDesign.emerald }
        if type.contains("crypto")                             { return AppDesign.orange }
        return AppDesign.accent
    }
}

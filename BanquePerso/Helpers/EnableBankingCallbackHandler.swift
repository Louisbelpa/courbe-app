import SwiftUI
import SwiftData

@MainActor
final class EnableBankingCallbackHandler: ObservableObject {
    @Published var isProcessing = false
    @Published var isSuccess = false
    @Published var progressMessage: String = "Connexion..."
    @Published var progressValue: Double = 0.0
    @Published var lastError: String?
    @Published var connectedAccounts: [EBAccount] = []
    
    /// Appelé en cas de succès de la synchronisation (pour redirection)
    var onSuccess: (() -> Void)?
    /// Déclenché quand CIC retourne plusieurs comptes courants : l'utilisateur doit choisir lesquels appartiennent à ce profil.
    @Published var isShowingAccountSelection = false
    @Published var pendingAccountsForSelection: [EBAccount] = []

    /// Profil qui a demandé la connexion, retenu jusqu'à la fin de la synchro même si l'utilisateur en change.
    private var target: (profileId: UUID, container: ModelContainer)?

    private func markSettingsBadge(profileId: UUID) {
        UserDefaults.standard.set(true, forKey: TabBadgeKeys.parametresKey(profileId: profileId))
    }

    func handleCallback(url: URL, profileManager: ProfileManager) {
        guard url.scheme == EnableBankingService.callbackScheme,
              url.host == "enablebanking-callback" else { return }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = components?.queryItems ?? []

        let state = params.first { $0.name == "state" }?.value
        let requestingId = EnableBankingService.authorizingProfileId(state: state, among: profileManager.profiles.map(\.id))
        let profile = profileManager.profiles.first { $0.id == requestingId } ?? profileManager.activeProfile
        EnableBankingService.forgetAuthorization(profileId: profile.id.uuidString)

        if let error = params.first(where: { $0.name == "error" })?.value {
            let desc = params.first(where: { $0.name == "error_description" })?.value ?? error
            lastError = desc
            markSettingsBadge(profileId: profile.id)
            return
        }

        guard let code = params.first(where: { $0.name == "code" })?.value else {
            lastError = "Pas de code d'autorisation dans le callback."
            markSettingsBadge(profileId: profile.id)
            return
        }

        target = (profile.id, profileManager.containerFor(profile))
        isProcessing = true
        isSuccess = false
        progressMessage = "Authentification réussie..."
        progressValue = 0.1
        lastError = nil

        Task {
            let result = await EnableBankingService.createSession(code: code, profileId: profile.id.uuidString)
            switch result {
            case .success(let accounts):
                connectedAccounts = accounts
                // Si plusieurs comptes courants (non-épargne), demander à l'utilisateur
                // lesquels appartiennent à ce profil avant de lancer le sync.
                let checkingAccounts = accounts.filter {
                    ($0.cashAccountType?.uppercased() ?? "") != "SVGS"
                }
                if checkingAccounts.count > 1 {
                    pendingAccountsForSelection = accounts
                    isShowingAccountSelection = true
                    isProcessing = false
                    // Le sync sera déclenché via confirmSelection() après la sélection
                } else {
                    defer { isProcessing = false }
                    await performSync()
                }
            case .failure(let err):
                isProcessing = false
                lastError = err.localizedDescription
                markSettingsBadge(profileId: profile.id)
            }
        }
    }

    /// Appelé par `EBAccountSelectionView` quand l'utilisateur confirme sa sélection.
    func confirmSelection(includedUids: Set<String>) {
        isShowingAccountSelection = false
        guard let target else { return }
        isProcessing = true
        // Calculer les UIDs exclus = tous les UIDs - ceux inclus par l'utilisateur
        let allUids = Set(pendingAccountsForSelection.map(\.uid))
        let excludedUids = allUids.subtracting(includedUids)
        EnableBankingService.saveExcludedEBUids(excludedUids, profileId: target.profileId.uuidString)
        Task {
            defer { isProcessing = false }
            await performSync()
        }
    }

    private func performSync() async {
        guard let target else { return }
        let syncResult = await EnableBankingService.syncAccountsAndTransactions(
            modelContext: target.container.mainContext,
            profileId: target.profileId.uuidString,
            onProgress: { msg, val in
                Task { @MainActor in
                    self.progressMessage = msg
                    self.progressValue = val
                }
            }
        )
        if case .failure(let err) = syncResult {
            lastError = err.localizedDescription
            markSettingsBadge(profileId: target.profileId)
        } else {
            // Succès
            self.progressMessage = "Synchronisation terminée avec succès !"
            self.progressValue = 1.0
            self.isSuccess = true
            
            // On attend 1.5s pour que l'utilisateur voie le message de succès / checkmark
            try? await Task.sleep(for: .seconds(1.5))
            self.isProcessing = false
            self.isSuccess = false
            self.onSuccess?()
        }
    }
}

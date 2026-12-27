import SwiftUI

@Observable
@MainActor
final class NavigationState {
    var selectedTab: Int = 0

    /// Destinations profondes possibles dans l'onglet Réglages (pile de navigation).
    enum SettingsRoute: Hashable {
        case enableBankingReconnect   // écran de (re)connexion Enable Banking, prêt à relancer
    }

    /// Pile de navigation de l'onglet Réglages, pilotable depuis les bannières (deep-link).
    var settingsPath: [SettingsRoute] = []

    enum AnalyseSubTab {
        case revenus
        case expenses
    }

    var pendingAnalyseSubTab: AnalyseSubTab?

    struct EpargnePeriod {
        let start: Date
        let end: Date
    }

    var showEpargneCategorySheet: Bool = false
    var epargnePeriod: EpargnePeriod?

    /// Si true : au retour au premier plan on ne force pas l’onglet Accueil (ex. formulaire Enable Banking).
    var suppressForegroundNavigateToHome = false

    func navigateToHome() {
        selectedTab = 0
    }

    func navigateToAnalyse(subTab: AnalyseSubTab? = nil) {
        if let subTab { pendingAnalyseSubTab = subTab }
        selectedTab = 1
    }

    func navigateToSettings() {
        settingsPath = []
        selectedTab = 3
    }

    /// Va dans Réglages ET pousse directement l'écran de reconnexion Enable Banking
    /// (prêt à relancer l'autorisation bancaire).
    func navigateToEnableBankingReconnect() {
        selectedTab = 3
        settingsPath = [.enableBankingReconnect]
    }

    func openEpargneCategory(periodStart: Date, periodEnd: Date) {
        epargnePeriod = EpargnePeriod(start: periodStart, end: periodEnd)
        showEpargneCategorySheet = true
    }

    func resetSheets() {
        showEpargneCategorySheet = false
        epargnePeriod = nil
    }
}

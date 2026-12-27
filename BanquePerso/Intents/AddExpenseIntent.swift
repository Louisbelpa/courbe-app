import AppIntents
import Foundation

private enum SiriProfileResolver {
    static func profileForIndex(_ index: Int) -> UserProfile? {
        let profiles = ProfileStore.shared.profiles
        guard index >= 0, index < profiles.count else { return nil }
        return profiles[index]
    }
}

// MARK: - App Intent pour consulter le solde Perso (profil 1)
struct QueryProfile1BalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "Consulter mon solde Perso"
    static var description = IntentDescription(
        "Retourne le dernier solde bancaire connu pour le profil Perso (profil 1).",
        categoryName: "Consultation"
    )

    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async -> some IntentResult & ProvidesDialog {
        guard let profile = SiriProfileResolver.profileForIndex(0) else {
            return .result(dialog: IntentDialog("Je n'ai pas trouvé de profil 1."))
        }

        let defaults = UserDefaults.standard
        let balanceKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profile.id)
        let dateKey = ProfileStore.defaultsKey("lastApiBalanceForNotificationsDate", profileId: profile.id)
        let balance = defaults.double(forKey: balanceKey)
        let syncDate = defaults.object(forKey: dateKey) as? Date

        let freshness: String = {
            guard let syncDate else { return "mise a jour inconnue" }
            let hours = Int(Date().timeIntervalSince(syncDate) / 3600)
            if hours <= 0 { return "mise a jour il y a moins d'une heure" }
            if hours == 1 { return "mise a jour il y a 1 heure" }
            return "mise a jour il y a \(hours) heures"
        }()

        return .result(
            dialog: IntentDialog("Solde \(profile.name) : \(balance.currencyFormatted), \(freshness).")
        )
    }
}

// MARK: - App Intent pour consulter le solde Joint (profil 2)
struct QueryProfile2BalanceIntent: AppIntent {
    static var title: LocalizedStringResource = "Consulter mon solde Joint"
    static var description = IntentDescription(
        "Retourne le dernier solde bancaire connu pour le profil Joint (profil 2).",
        categoryName: "Consultation"
    )

    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async -> some IntentResult & ProvidesDialog {
        guard let profile = SiriProfileResolver.profileForIndex(1) else {
            return .result(dialog: IntentDialog("Je n'ai pas trouvé de profil 2."))
        }

        let defaults = UserDefaults.standard
        let balanceKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profile.id)
        let dateKey = ProfileStore.defaultsKey("lastApiBalanceForNotificationsDate", profileId: profile.id)
        let balance = defaults.double(forKey: balanceKey)
        let syncDate = defaults.object(forKey: dateKey) as? Date

        let freshness: String = {
            guard let syncDate else { return "mise a jour inconnue" }
            let hours = Int(Date().timeIntervalSince(syncDate) / 3600)
            if hours <= 0 { return "mise a jour il y a moins d'une heure" }
            if hours == 1 { return "mise a jour il y a 1 heure" }
            return "mise a jour il y a \(hours) heures"
        }()

        return .result(
            dialog: IntentDialog("Solde \(profile.name) : \(balance.currencyFormatted), \(freshness).")
        )
    }
}

// MARK: - Raccourcis suggérés à l'utilisateur
struct BanquePersoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QueryProfile1BalanceIntent(),
            phrases: [
                "Quel est le solde du profil 1 dans \(.applicationName)",
                "Consulter le solde du profil 1 dans \(.applicationName)"
            ],
            shortTitle: "Solde Perso",
            systemImageName: "person.fill"
        )
        AppShortcut(
            intent: QueryProfile2BalanceIntent(),
            phrases: [
                "Quel est le solde du profil 2 dans \(.applicationName)",
                "Consulter le solde du profil 2 dans \(.applicationName)"
            ],
            shortTitle: "Solde Joint",
            systemImageName: "person.2.fill"
        )
    }
}

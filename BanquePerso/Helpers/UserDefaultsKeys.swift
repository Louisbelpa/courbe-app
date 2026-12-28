import Foundation

/// Centralise toutes les clés UserDefaults de l'application.
///
/// **Règle d'usage :**
/// - Les clés **globales** (non scopées par profil) utilisent directement la constante.
/// - Les clés **scopées par profil** passent par `ProfileStore.defaultsKey(_:)` ou
///   `ProfileStore.defaultsKey(_:profileId:)` avec la base définie ici.
///
/// Regrouper les clés ici évite les typos et facilite l'audit des données stockées.
enum UserDefaultsKeys {

    // MARK: - Clés globales (partagées entre profils)

    /// Profil actif au dernier lancement.
    static let activeProfileId = "activeProfileId"

    /// Migration JWT Finary (ancienne clé globale → per-profil). Flag booléen.
    static let finaryJWTMigrationDone = "KeychainHelper.finaryJWTMigrationDone"

    /// Migration Enable Banking (ancienne clé globale → per-profil). Flag booléen.
    static let ebCredentialsMigrationDone = "KeychainHelper.ebCredentialsMigrationDone"

    // MARK: - Bases de clés scopées par profil

    /// Jour de salaire (Int). Clé complète : `ProfileStore.defaultsKey(salaryDay)`.
    static let salaryDay = "salaryDay"

    /// Dernier rafraîchissement Enable Banking (Date).
    static let lastRefreshDate = "lastRefreshDate"

    /// Dernier solde API pour les notifications (Double).
    static let lastApiBalanceForNotifications = "lastApiBalanceForNotifications"

    /// Dernier rafraîchissement du portefeuille (Date).
    static let portfolioLastRefreshDate = "portfolioLastRefreshDate"

    /// Lignes de bourse reçues de Finary et derniers cours (Data, `MarketBook`).
    static let marketBook = "marketBook"

    /// Mots-clés salaire personnalisés (Array<String>).
    static let customSalaryKeywords = "customSalaryKeywords"

    /// Mots-clés de récurrence mensuelle forcée (Array<String>).
    static let forcedMonthlyRecurringKeywords = "forcedMonthlyRecurringKeywords"

    /// Nom du titulaire du compte (String) pour la détection des virements Livret A.
    static let savingsOwnerName = SavingsOwnerStore.key

    // MARK: - Bases reliquat auto (auto carry-over)

    static let autoCarryOverPeriodStart    = "autoCarryOver.periodStartTs"
    static let autoCarryOverAmount         = "autoCarryOver.amount"
    static let autoCarryOverDetectedSalary = "autoCarryOver.detectedSalaryAtStart"
    static let autoCarryOverRawBalance     = "autoCarryOver.rawBalanceAtComputation"
    static let autoCarryOverNetOther       = "autoCarryOver.netOtherSinceStart"
    static let autoCarryOverHistory        = "autoCarryOver.history"
    static let autoCarryOverBreakdown      = "autoCarryOver.breakdown"

    // MARK: - Apparence (globale)

    /// Booléen : accueil en courbe (`CurveRootView`) plutôt que les onglets classiques. Activé par défaut.
    static let curveDesign = "curveDesign"

    // MARK: - Onboarding

    /// Booléen : l'onboarding a été complété (clé globale).
    static let onboardingCompleted = "onboardingCompleted"

    // MARK: - Notifications (globales — une seule heure pour tous les profils)

    static let notificationsMorningEnabled     = "notificationsMorningEnabled"
    static let notificationsEveningEnabled     = "notificationsEveningEnabled"
    static let notificationsMorningTimeHour    = "notificationsMorningTimeHour"
    static let notificationsMorningTimeMinute  = "notificationsMorningTimeMinute"
    static let notificationsEveningTimeHour    = "notificationsEveningTimeHour"
    static let notificationsEveningTimeMinute  = "notificationsEveningTimeMinute"
    static let billReminderEnabled             = "billReminderEnabled"
    static let billReminderDaysBefore          = "billReminderDaysBefore"
}

import Foundation
import Observation

/// Centralise les accès UserDefaults scopés par profil.
///
/// **Problème résolu :** les 35+ accès `UserDefaults.standard.set/get(forKey:)`
/// construits à la main (`ProfileStore.defaultsKey(base, profileId: pid)`) sont
/// remplacés par des propriétés type-safe sur cette classe.
///
/// **Usage :**
/// ```swift
/// let prefs = ProfilePreferencesStore.store(for: profileId)
/// if prefs.canAutoSync() { ... }
/// prefs.lastRefreshDate = Date()
/// ```
@Observable
@MainActor
final class ProfilePreferencesStore {

    private let profileId: UUID
    private let defaults: UserDefaults

    init(profileId: UUID, defaults: UserDefaults = .standard) {
        self.profileId = profileId
        self.defaults = defaults
    }

    // MARK: - Cache par profil (une instance par profileId)

    private static var _cache: [UUID: ProfilePreferencesStore] = [:]

    static func store(for profileId: UUID) -> ProfilePreferencesStore {
        if let existing = _cache[profileId] { return existing }
        let store = ProfilePreferencesStore(profileId: profileId)
        _cache[profileId] = store
        return store
    }

    static func releaseStore(for profileId: UUID) {
        _cache.removeValue(forKey: profileId)
    }

    // MARK: - Clé scopée

    func key(_ base: String) -> String {
        "\(base)_\(profileId.uuidString)"
    }

    // MARK: - Sync

    /// Date du dernier refresh Enable Banking réussi (throttle 30 min).
    var lastRefreshDate: Date? {
        get { defaults.object(forKey: key(UserDefaultsKeys.lastRefreshDate)) as? Date }
        set { defaults.set(newValue, forKey: key(UserDefaultsKeys.lastRefreshDate)) }
    }

    /// Date du dernier fetch solde API (throttle 5 min).
    var lastBalanceFetchDate: Date? {
        get { defaults.object(forKey: key("lastBalanceFetchDate")) as? Date }
        set { defaults.set(newValue, forKey: key("lastBalanceFetchDate")) }
    }

    /// Date de la dernière synchro ratée (banque injoignable) : la suivante est retentée après 5 min, pas 30.
    var lastFailedSyncDate: Date? {
        get { defaults.object(forKey: key("lastFailedSyncDate")) as? Date }
        set { defaults.set(newValue, forKey: key("lastFailedSyncDate")) }
    }

    /// Solde relevé juste après le dernier import d'opérations réussi (nil = jamais).
    var balanceAtLastTransactionSync: Double? {
        get { defaults.object(forKey: key("balanceAtLastTransactionSync")) as? Double }
        set { defaults.set(newValue, forKey: key("balanceAtLastTransactionSync")) }
    }

    /// `true` si le solde a bougé depuis le dernier import : des opérations manquent en local.
    func isBalanceAheadOfTransactions(_ balance: Double) -> Bool {
        guard let reference = balanceAtLastTransactionSync else { return false }
        return abs(balance - reference) >= 0.005
    }

    // MARK: - Cache solde API

    /// Dernier solde API persisté (Double brut, 0 si absent).
    var lastApiBalanceRaw: Double {
        get { defaults.double(forKey: key(UserDefaultsKeys.lastApiBalanceForNotifications)) }
        set { defaults.set(newValue, forKey: key(UserDefaultsKeys.lastApiBalanceForNotifications)) }
    }

    /// Date du dernier solde API persisté (nil = jamais récupéré).
    var lastApiBalanceDate: Date? {
        defaults.object(forKey: key("lastApiBalanceForNotificationsDate")) as? Date
    }

    /// Persiste le solde API et met à jour les dates de cache.
    func setLastApiBalance(_ balance: Double) {
        defaults.set(balance, forKey: key(UserDefaultsKeys.lastApiBalanceForNotifications))
        let now = Date()
        defaults.set(now, forKey: key("lastApiBalanceForNotificationsDate"))
        defaults.set(now, forKey: key("lastBalanceFetchDate"))
    }

    // MARK: - Badges

    /// Compteur de nouvelles transactions pour le badge de l'onglet Analyse.
    var analyseTabNewTransactionsCount: Int {
        get { defaults.integer(forKey: key("analyseTabNewTransactionsCount")) }
        set { defaults.set(newValue, forKey: key("analyseTabNewTransactionsCount")) }
    }

    // MARK: - Cache Siri/AppIntents

    /// Persiste les dépenses de la période courante pour les raccourcis Siri.
    func setLastPeriodExpenses(_ amount: Double) {
        defaults.set(amount, forKey: key("lastPeriodExpensesForIntents"))
        defaults.set(Date(), forKey: key("lastPeriodExpensesForIntentsDate"))
    }

    // MARK: - Throttle helpers

    /// `true` si le throttle de 30 min est écoulé (ou jamais synchro).
    func canAutoSync(interval: TimeInterval = 1800) -> Bool {
        guard let last = lastRefreshDate else { return true }
        return Date().timeIntervalSince(last) >= interval
    }

    /// `true` si la dernière synchro n'a pas échoué il y a moins de 5 min.
    func canRetryFailedSync(interval: TimeInterval = 300) -> Bool {
        guard let last = lastFailedSyncDate else { return true }
        return Date().timeIntervalSince(last) >= interval
    }

    /// `true` si le throttle de 5 min sur le fetch solde est écoulé.
    func canFetchBalance(interval: TimeInterval = 300) -> Bool {
        guard let last = lastBalanceFetchDate else { return true }
        return Date().timeIntervalSince(last) >= interval
    }
}

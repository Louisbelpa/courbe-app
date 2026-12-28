import Foundation
import UserNotifications

// MARK: - Notifications locales

/// Planification des notifications locales : solde compte courant à 9h et 19h.
enum NotificationScheduler {

    static let balanceMorningID = "balance-morning-9h"
    static let balanceEveningID = "balance-evening-19h"
    static let userDefaultsKeyMorning = "notificationsBalanceMorningEnabled"
    static let userDefaultsKeyEvening = "notificationsBalanceEveningEnabled"
    static let userDefaultsKeyMorningTimeHour = "notificationsBalanceMorningTimeHour"
    static let userDefaultsKeyMorningTimeMinute = "notificationsBalanceMorningTimeMinute"
    static let userDefaultsKeyEveningTimeHour = "notificationsBalanceEveningTimeHour"
    static let userDefaultsKeyEveningTimeMinute = "notificationsBalanceEveningTimeMinute"
    static let testNotificationID = "balance-test-notification"

    private static func intForKey(_ key: String, defaultValue: Int) -> Int {
        let ud = UserDefaults.standard
        if ud.object(forKey: key) == nil { return defaultValue }
        return ud.integer(forKey: key)
    }

    static func configuredMorningHour() -> Int {
        intForKey(userDefaultsKeyMorningTimeHour, defaultValue: 9)
    }
    static func configuredMorningMinute() -> Int {
        intForKey(userDefaultsKeyMorningTimeMinute, defaultValue: 0)
    }
    static func configuredEveningHour() -> Int {
        intForKey(userDefaultsKeyEveningTimeHour, defaultValue: 19)
    }
    static func configuredEveningMinute() -> Int {
        intForKey(userDefaultsKeyEveningTimeMinute, defaultValue: 0)
    }

    /// Formate un montant pour le corps de la notification.
    private static func formatBalance(_ balance: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.currencyCode = "EUR"
        return formatter.string(from: NSNumber(value: balance)) ?? "\(balance) \u{20AC}"
    }

    /// Construit le corps de la notification avec les soldes de tous les profils.
    static func notificationBody(for balances: [(name: String, balance: Double)]) -> String {
        let filtered = balances.filter { $0.balance != 0 }
        guard !filtered.isEmpty else { return "Solde indisponible" }
        if filtered.count == 1 {
            return "Solde \(filtered[0].name) : \(formatBalance(filtered[0].balance))"
        }
        let lines = filtered.map { "\($0.name) : \(formatBalance($0.balance))" }
        return lines.joined(separator: "\n")
    }

    /// Récupère les soldes de tous les profils ayant Enable Banking configuré.
    /// Utilise le cache UserDefaults (mis à jour au sync) pour éviter des appels API multiples.
    static func fetchAllProfileBalances() async -> [(name: String, balance: Double)] {
        let profiles = ProfileStore.shared.profiles
        var results: [(name: String, balance: Double)] = []
        for profile in profiles {
            let pid = profile.id.uuidString
            let hasSession = KeychainHelper.loadEBSessionId(profileId: pid) != nil
            guard hasSession else { continue }
            guard let data = KeychainHelper.loadEBAccounts(profileId: pid),
                  let ebAccounts = try? JSONDecoder().decode([EBAccount].self, from: data),
                  !ebAccounts.isEmpty else { continue }
            let cacheKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profile.id)
            let cached = UserDefaults.standard.double(forKey: cacheKey)
            results.append((name: profile.name, balance: cached))
        }
        return results
    }

    /// Rafraîchit les soldes API pour tous les profils, puis met à jour les caches.
    static func refreshAllProfileBalances() async -> [(name: String, balance: Double)] {
        let profiles = ProfileStore.shared.profiles
        var results: [(name: String, balance: Double)] = []
        let currentActiveId = ProfileStore.shared.activeProfile.id
        for profile in profiles {
            let pid = profile.id.uuidString
            let hasSession = KeychainHelper.loadEBSessionId(profileId: pid) != nil
            guard hasSession else { continue }
            guard let data = KeychainHelper.loadEBAccounts(profileId: pid),
                  let ebAccounts = try? JSONDecoder().decode([EBAccount].self, from: data),
                  !ebAccounts.isEmpty else { continue }

            if profile.id == currentActiveId {
                let apiBalance = await EnableBankingService.fetchTotalBalanceFromAPI(profileId: profile.id)
                let cacheKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profile.id)
                let previous = UserDefaults.standard.double(forKey: cacheKey)
                let effective = apiBalance != 0 ? apiBalance : previous
                if apiBalance != 0 {
                    UserDefaults.standard.set(effective, forKey: cacheKey)
                    UserDefaults.standard.set(Date(), forKey: ProfileStore.defaultsKey("lastApiBalanceForNotificationsDate", profileId: profile.id))
                }
                results.append((name: profile.name, balance: effective))
            } else {
                let cacheKey = ProfileStore.defaultsKey("lastApiBalanceForNotifications", profileId: profile.id)
                let cached = UserDefaults.standard.double(forKey: cacheKey)
                results.append((name: profile.name, balance: cached))
            }
        }
        return results
    }

    /// Demande l'autorisation aux notifications (à appeler avant de planifier).
    static func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async { completion?(granted) }
        }
    }

    /// Planifie la notification « solde compte courant » chaque matin à 9h.
    static func scheduleBalanceMorning(balances: [(name: String, balance: Double)]) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Ma banque"
            content.body = notificationBody(for: balances)
            content.sound = .default
            var dateComponents = DateComponents()
            dateComponents.hour = configuredMorningHour()
            dateComponents.minute = configuredMorningMinute()
            let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
            let request = UNNotificationRequest(identifier: balanceMorningID, content: content, trigger: trigger)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [balanceMorningID])
            UNUserNotificationCenter.current().add(request)
        }
    }

    /// Planifie la notification « solde compte courant » chaque soir à 19h.
    static func scheduleBalanceEvening(balances: [(name: String, balance: Double)]) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Ma banque"
            content.body = notificationBody(for: balances)
            content.sound = .default
            var dateComponents = DateComponents()
            dateComponents.hour = configuredEveningHour()
            dateComponents.minute = configuredEveningMinute()
            let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
            let request = UNNotificationRequest(identifier: balanceEveningID, content: content, trigger: trigger)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [balanceEveningID])
            UNUserNotificationCenter.current().add(request)
        }
    }

    static func cancelBalanceMorning() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [balanceMorningID])
    }

    static func cancelBalanceEvening() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [balanceEveningID])
    }

    static func isMorningScheduled(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            DispatchQueue.main.async {
                completion(requests.contains { $0.identifier == balanceMorningID })
            }
        }
    }

    static func isEveningScheduled(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            DispatchQueue.main.async {
                completion(requests.contains { $0.identifier == balanceEveningID })
            }
        }
    }

    /// Envoie immédiatement une notification de test (debug).
    static func sendTestNotification(balances: [(name: String, balance: Double)]) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Ma banque — Test"
            content.body = notificationBody(for: balances)
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
            let request = UNNotificationRequest(identifier: testNotificationID, content: content, trigger: trigger)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [testNotificationID])
            UNUserNotificationCenter.current().add(request)
        }
    }
}

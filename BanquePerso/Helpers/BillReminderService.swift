import Foundation
import SwiftData
@preconcurrency import UserNotifications

/// Point 8 — Rappels de factures.
/// Envoie une notification locale X jours avant une charge récurrente importante.
@MainActor
enum BillReminderService {

    private static let userDefaultsKey = "billReminderDaysBefore"
    private static var lastScheduledKey: String { ProfileStore.defaultsKey("billRemindersLastScheduled") }
    private static let notificationPrefix = "bill-reminder-"

    /// Nombre de jours avant la charge à rappeler (configurable dans Paramètres).
    static var daysBefore: Int {
        get { UserDefaults.standard.integer(forKey: userDefaultsKey).clamped(to: 1...7) }
        set { UserDefaults.standard.set(newValue, forKey: userDefaultsKey) }
    }

    /// Active/désactive les rappels.
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "billRemindersEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "billRemindersEnabled") }
    }

    /// Seuil minimum pour déclencher un rappel (en €).
    static var minimumAmount: Double {
        get {
            let v = UserDefaults.standard.double(forKey: "billReminderMinAmount")
            return v > 0 ? v : 30
        }
        set { UserDefaults.standard.set(newValue, forKey: "billReminderMinAmount") }
    }

    /// Planifie les rappels pour les prochaines charges récurrentes.
    /// Doit être appelée à chaque lancement de l'app ou refresh.
    static func scheduleReminders(context: ModelContext) {
        guard isEnabled else {
            removeAllReminders()
            return
        }

        // Récupérer les charges récurrentes mensuelles
        let recurringExpenses = QueryOptimization.fetchRecurringExpenses(context: context, limit: 200)
            .filter { $0.amount >= minimumAmount }

        // Dédupliquer par marchand (garder la plus récente)
        var uniqueByMerchant: [String: Transaction] = [:]
        for tx in recurringExpenses {
            let key = tx.merchant.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if let existing = uniqueByMerchant[key] {
                if tx.date > existing.date { uniqueByMerchant[key] = tx }
            } else {
                uniqueByMerchant[key] = tx
            }
        }

        // Supprimer les anciens rappels
        removeAllReminders()

        let cal = Calendar.current
        let center = UNUserNotificationCenter.current()

        for (_, tx) in uniqueByMerchant {
            // Estimer la prochaine date de prélèvement
            guard let nextDate = estimateNextDate(for: tx) else { continue }

            // Date du rappel = nextDate - daysBefore
            guard let reminderDate = cal.date(byAdding: .day, value: -daysBefore, to: nextDate),
                  reminderDate > Date() else { continue }

            let content = UNMutableNotificationContent()
            content.title = "Rappel de facture"
            content.body = "\(tx.displayTitle) · \(tx.amount.currencyFormatted) prévu le \(nextDate.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR"))))"
            content.sound = .default

            let components = cal.dateComponents([.year, .month, .day, .hour, .minute], from: reminderDate)
            var triggerComponents = components
            triggerComponents.hour = 9 // Rappel à 9h du matin
            triggerComponents.minute = 0

            let trigger = UNCalendarNotificationTrigger(dateMatching: triggerComponents, repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(notificationPrefix)\(tx.id.uuidString)",
                content: content,
                trigger: trigger
            )
            center.add(request)
        }

        UserDefaults.standard.set(Date(), forKey: lastScheduledKey)
        AppLogger.data.info("Rappels de factures programmés : \(uniqueByMerchant.count) charges récurrentes")
    }

    /// Supprime tous les rappels de factures planifiés.
    static func removeAllReminders() {
        let center = UNUserNotificationCenter.current()
        let prefix = notificationPrefix
        center.getPendingNotificationRequests { requests in
            let ids = requests
                .filter { $0.identifier.hasPrefix(prefix) }
                .map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    // MARK: - Private

    /// Estime la prochaine date de prélèvement basée sur le pattern historique.
    private static func estimateNextDate(for tx: Transaction) -> Date? {
        let cal = Calendar.current
        let dayOfMonth = cal.component(.day, from: tx.date)
        let frequency = tx.recurrenceFrequency ?? .monthly

        switch frequency {
        case .weekly:
            return cal.date(byAdding: .weekOfYear, value: 1, to: tx.date)
        case .monthly:
            // Prendre le même jour du mois prochain
            var nextComponents = cal.dateComponents([.year, .month], from: Date())
            nextComponents.day = dayOfMonth
            if let nextDate = cal.date(from: nextComponents), nextDate > Date() {
                return nextDate
            }
            // Sinon, mois suivant
            nextComponents.month = (nextComponents.month ?? 1) + 1
            return cal.date(from: nextComponents)
        case .quarterly:
            return cal.date(byAdding: .month, value: 3, to: tx.date)
        case .yearly:
            return cal.date(byAdding: .year, value: 1, to: tx.date)
        }
    }
}

// MARK: - Clamp helper

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}

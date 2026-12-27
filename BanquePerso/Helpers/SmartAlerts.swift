import Foundation
import SwiftData
import UserNotifications

/// Point inhabituel à signaler : hausse de tarif, prélèvement manquant ou en double, solde bientôt négatif.
struct SmartAlert: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case priceIncrease, missingCharge, repeatedCharge, lowBalance
    }

    /// Stable d'un calcul à l'autre : une alerte n'est notifiée, ou masquée, qu'une fois.
    let id: String
    let kind: Kind
    let title: String
    let message: String

    var icon: String {
        switch kind {
        case .priceIncrease: return "arrow.up.right.circle.fill"
        case .missingCharge: return "questionmark.circle.fill"
        case .repeatedCharge: return "doc.on.doc.fill"
        case .lowBalance: return "exclamationmark.triangle.fill"
        }
    }

    /// Au-delà, une hausse ou un doublon n'est plus une nouvelle.
    private static let newsDays = 35

    /// - Parameter isFresh: opérations importées récemment ; sinon un prélèvement « manquant » est peut-être seulement pas encore importé.
    static func evaluate(
        overview: RecurringOverview,
        forecast: RecurringForecast?,
        marks: ManualChargeMarks,
        isFresh: Bool,
        now: Date = Date()
    ) -> [SmartAlert] {
        var alerts: [SmartAlert] = []

        if let low = forecast?.lowestBeforeSalary, low.balance < 0, let forecast {
            let salary = dayLabel(forecast.nextSalary)
            alerts.append(SmartAlert(
                id: "low|\(stamp(forecast.nextSalary))",
                kind: .lowBalance,
                title: "Solde bientôt négatif",
                message: "\(low.balance.currencyFormatted) prévus le \(dayLabel(low.date)), avant le salaire du \(salary)."
            ))
        }

        for series in overview.active where !series.isIncome {
            if let increase = series.increase, let previous = series.previousAmount, let date = series.changeDate,
               RecurrenceCalendar.days(from: date, to: now) <= newsDays {
                alerts.append(SmartAlert(
                    id: "price|\(series.labelKey)|\(Int((series.amount * 100).rounded()))",
                    kind: .priceIncrease,
                    title: "\(series.name) augmente",
                    message: "\(previous.currencyFormatted) → \(series.amount.currencyFormatted), soit +\((increase * series.annualCost / series.amount).currencyFormatted) par an."
                ))
            }
            if let date = series.repeatedOn, RecurrenceCalendar.days(from: date, to: now) <= newsDays {
                alerts.append(SmartAlert(
                    id: "twice|\(series.labelKey)|\(stamp(date))",
                    kind: .repeatedCharge,
                    title: "\(series.name) prélevé deux fois ?",
                    message: "Deux débits de \(series.amount.currencyFormatted) à quelques jours d'écart, le dernier le \(dayLabel(date))."
                ))
            }
            if isFresh, series.isRegular, marks.paid.isDisjoint(with: series.memberIds),
               RecurrenceCalendar.days(from: series.nextDate, to: now) > RecurrenceCalendar.lateAfterDays(series.frequency) {
                alerts.append(SmartAlert(
                    id: "missing|\(series.labelKey)|\(stamp(series.nextDate))",
                    kind: .missingCharge,
                    title: "\(series.name) n'est pas passé",
                    message: "\(series.amount.currencyFormatted) attendus vers le \(dayLabel(series.nextDate))."
                ))
            }
        }
        return alerts
    }

    private static func stamp(_ date: Date) -> Int {
        Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970)
    }

    static func dayLabel(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "fr_FR")))
    }
}

// MARK: - Mémoire et notifications

enum SmartAlertStore {
    static let notificationsEnabledKey = "smartAlertsNotificationsEnabled"

    static var notificationsEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: notificationsEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: notificationsEnabledKey) }
    }

    enum Journal: String { case dismissed = "smartAlertsDismissed", notified = "smartAlertsNotified" }

    private static let retention: TimeInterval = 120 * 86_400

    static func ids(_ journal: Journal, profileId: UUID) -> Set<String> {
        Set(entries(journal, profileId: profileId).keys)
    }

    static func add(_ ids: [String], to journal: Journal, profileId: UUID) {
        guard !ids.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        var current = entries(journal, profileId: profileId).filter { now - $0.value < retention }
        for id in ids { current[id] = now }
        UserDefaults.standard.set(current, forKey: ProfileStore.defaultsKey(journal.rawValue, profileId: profileId))
    }

    private static func entries(_ journal: Journal, profileId: UUID) -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: ProfileStore.defaultsKey(journal.rawValue, profileId: profileId)) as? [String: Double] ?? [:]
    }

    // MARK: Période connue de l'accueil

    private static let periodKey = "smartAlertsPeriod"

    /// Mémorisée par l'accueil : une tâche de fond n'a pas toujours accès au profil qui porte le salaire.
    static func savePeriod(start: Date, nextSalary: Date, profileId: UUID) {
        UserDefaults.standard.set(
            [start.timeIntervalSince1970, nextSalary.timeIntervalSince1970],
            forKey: ProfileStore.defaultsKey(periodKey, profileId: profileId)
        )
    }

    static func period(profileId: UUID) -> (start: Date, nextSalary: Date)? {
        guard let raw = UserDefaults.standard.array(forKey: ProfileStore.defaultsKey(periodKey, profileId: profileId)) as? [Double],
              raw.count == 2 else { return nil }
        return (Date(timeIntervalSince1970: raw[0]), Date(timeIntervalSince1970: raw[1]))
    }

    // MARK: Notifications

    /// Après une synchro en arrière-plan réussie : une notification par nouvelle alerte.
    @MainActor
    static func notifyAfterBackgroundSync(profile: UserProfile, container: ModelContainer) async {
        guard notificationsEnabled, let period = period(profileId: profile.id) else { return }
        let overview = await RecurringOverview.load(container: container, profileId: profile.id)
        let marks = ManualChargeMarks.load(profileId: profile.id, periodStart: period.start)

        var forecast: RecurringForecast?
        // Salaire arrivé depuis la dernière ouverture : la période connue n'est plus la bonne, pas de prévision.
        if period.nextSalary > Date(), let balance = balanceIncludingPending(profile: profile, context: container.mainContext) {
            forecast = RecurringForecast(
                overview: overview,
                startingBalance: balance,
                nextSalary: period.nextSalary,
                periodStart: period.start,
                horizon: period.nextSalary,
                marks: marks
            )
        }

        let known = ids(.notified, profileId: profile.id).union(ids(.dismissed, profileId: profile.id))
        let alerts = SmartAlert.evaluate(overview: overview, forecast: forecast, marks: marks, isFresh: true)
            .filter { !known.contains($0.id) }
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.subtitle = profile.name
            content.body = alert.message
            content.sound = .default
            let request = UNNotificationRequest(identifier: "smart-alert-\(profile.id)-\(alert.id)", content: content, trigger: nil)
            do {
                try await UNUserNotificationCenter.current().add(request)
                add([alert.id], to: .notified, profileId: profile.id)
            } catch {
                AppLogger.data.error("SmartAlertStore: notification impossible — \(error.localizedDescription)")
            }
        }
    }

    /// Même base que l'accueil : solde de la banque et opérations en attente des comptes courants.
    @MainActor
    private static func balanceIncludingPending(profile: UserProfile, context: ModelContext) -> Double? {
        let prefs = ProfilePreferencesStore.store(for: profile.id)
        guard prefs.lastApiBalanceDate != nil else { return nil }
        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let currentIds = Set(accounts.filter { !$0.isHidden && !$0.isSavings }.map(\.id))
        let pending = DashboardUpcomingEngine.compute(context: context, currentAccountIds: currentIds, profileId: profile.id).upcoming
            .filter { tx in tx.account.map { currentIds.contains($0.id) } ?? true }
            .reduce(0) { $0 + ($1.type == .income ? $1.amount : -$1.amount) }
        return prefs.lastApiBalanceRaw + pending
    }
}

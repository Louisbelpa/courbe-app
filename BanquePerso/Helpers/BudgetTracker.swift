import Foundation
import SwiftData
import UserNotifications

/// Suivi des budgets par catégorie avec calcul de progression et alertes.
enum BudgetTracker {

    struct BudgetStatus: Identifiable {
        let category: Category
        let budgetAmount: Double
        let spentAmount: Double
        var id: UUID { category.id }

        /// Progression de 0.0 à 1.0+ (peut dépasser 1.0 si le budget est dépassé).
        var progress: Double {
            guard budgetAmount > 0 else { return 0 }
            return spentAmount / budgetAmount
        }

        /// Montant restant (négatif si dépassé).
        var remaining: Double { budgetAmount - spentAmount }

        /// Le budget est dépassé.
        var isOverBudget: Bool { spentAmount > budgetAmount }

        /// Le budget est proche du seuil (>= 80%).
        var isNearLimit: Bool { progress >= 0.8 && !isOverBudget }
        /// Alerte de tendance (hausse inhabituelle vs moyenne mobile des 3 derniers mois).
        var isTrendAlert: Bool = false
    }

    /// Calcule le statut budgétaire pour toutes les catégories avec un budget défini.
    /// Filtre les transactions de la période donnée.
    @MainActor
    static func computeBudgetStatuses(
        context: ModelContext,
        periodStart: Date,
        periodEnd: Date
    ) -> [BudgetStatus] {
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let categoriesWithBudget = categories.filter { ($0.budgetAmount ?? 0) > 0 }

        guard !categoriesWithBudget.isEmpty else { return [] }

        var txDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= periodStart && t.date < periodEnd && !t.isHidden
            }
        )
        txDescriptor.fetchLimit = 2000
        let periodExpenses = ((try? context.fetch(txDescriptor)) ?? []).filter { $0.type == .expense }

        // Single-pass accumulation instead of N× linear filter
        var spentByCategory: [UUID: Double] = [:]
        for tx in periodExpenses {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    guard let catId = split.category?.id else { continue }
                    spentByCategory[catId, default: 0] += split.amount
                }
            } else {
                guard let catId = tx.category?.id else { continue }
                spentByCategory[catId, default: 0] += tx.amount
            }
        }

        return categoriesWithBudget.map { category in
            BudgetStatus(
                category: category,
                budgetAmount: category.budgetAmount ?? 0,
                spentAmount: spentByCategory[category.id] ?? 0
            )
        }.sorted { $0.progress > $1.progress }
    }

    /// Catégories qui dépassent ou approchent leur budget.
    @MainActor
    static func alertStatuses(
        context: ModelContext,
        periodStart: Date,
        periodEnd: Date
    ) -> [BudgetStatus] {
        computeBudgetStatuses(context: context, periodStart: periodStart, periodEnd: periodEnd)
            .filter { $0.isOverBudget || $0.isNearLimit }
    }

    @MainActor
    static func trendAlertStatuses(
        context: ModelContext,
        periodStart: Date,
        periodEnd: Date,
        maxAlerts: Int = 2
    ) -> [BudgetStatus] {
        let cal = Calendar.current
        guard let threeMonthsAgo = cal.date(byAdding: .month, value: -3, to: periodStart) else { return [] }

        var txDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= threeMonthsAgo && t.date < periodEnd && !t.isHidden
            }
        )
        txDescriptor.fetchLimit = 4000
        let expenses = ((try? context.fetch(txDescriptor)) ?? []).filter { $0.type == .expense }

        let current = expenses.filter { $0.date >= periodStart && $0.date < periodEnd }
        let history = expenses.filter { $0.date >= threeMonthsAgo && $0.date < periodStart }

        var currentByCategory: [UUID: Double] = [:]
        for tx in current {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    guard let catId = split.category?.id else { continue }
                    currentByCategory[catId, default: 0] += split.amount
                }
            } else {
                guard let catId = tx.category?.id else { continue }
                currentByCategory[catId, default: 0] += tx.amount
            }
        }

        // 3 mois glissants : moyenne mensuelle simple = total / 3
        var avgByCategory: [UUID: Double] = [:]
        for tx in history {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    guard let catId = split.category?.id else { continue }
                    avgByCategory[catId, default: 0] += split.amount / 3.0
                }
            } else {
                guard let catId = tx.category?.id else { continue }
                avgByCategory[catId, default: 0] += tx.amount / 3.0
            }
        }

        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let categoryById = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        var alerts: [BudgetStatus] = []
        for (catId, currentAmount) in currentByCategory {
            guard let avg = avgByCategory[catId], avg > 0 else { continue }
            guard currentAmount > (avg * 1.5) else { continue }
            guard let category = categoryById[catId] else { continue }
            alerts.append(BudgetStatus(
                category: category,
                budgetAmount: category.budgetAmount ?? 0,
                spentAmount: currentAmount,
                isTrendAlert: true
            ))
        }
        return Array(alerts.sorted { $0.spentAmount > $1.spentAmount }.prefix(maxAlerts))
    }

    // MARK: - Notifications locales de dépassement

    /// Vérifie les budgets et envoie une notification si un budget est dépassé.
    @MainActor
    static func checkAndNotifyIfNeeded(context: ModelContext, periodStart: Date, periodEnd: Date) {
        let statuses = computeBudgetStatuses(context: context, periodStart: periodStart, periodEnd: periodEnd)
        let overBudget = statuses.filter { $0.isOverBudget }

        guard !overBudget.isEmpty else { return }

        // Évite de spammer : une seule notification par jour max
        let lastNotifKey = ProfileStore.defaultsKey("lastBudgetAlertDate")
        let today = Calendar.current.startOfDay(for: .now)
        if let lastDate = UserDefaults.standard.object(forKey: lastNotifKey) as? Date,
           Calendar.current.isDate(lastDate, inSameDayAs: today) {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Budget dépassé"
        if overBudget.count == 1, let first = overBudget.first {
            content.body = "\(first.category.name) : \(first.spentAmount.currencyFormatted) / \(first.budgetAmount.currencyFormatted)"
        } else {
            let names = overBudget.prefix(3).map { $0.category.name }.joined(separator: ", ")
            content.body = "\(overBudget.count) catégorie(s) dépassée(s) : \(names)"
        }
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: "budget-alert-\(today.timeIntervalSince1970)", content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
        HapticService.budgetAlert()

        UserDefaults.standard.set(today, forKey: lastNotifKey)
        AppLogger.budget.info("Notification de dépassement de budget envoyée pour \(overBudget.count) catégorie(s)")
    }
}

import Foundation
import SwiftData

// MARK: - Limites de fetch (#17 — magic numbers nommés)

/// Limites de fetch SwiftData utilisées à travers toute l'application.
///
/// Centraliser ici évite les magic numbers dispersés et garantit la cohérence entre
/// `QueryOptimization`, `DashboardViewModel` et `SalaryDetection`.
enum FetchLimits {
    /// Transactions d'une période (dashboard principal).
    static let periodTransactions      = 1_500
    /// Transactions pour la détection de salaire (2 ans de recul).
    static let salaryDetection         = 12_000
    /// Transactions récurrentes (charges prévisionnelles).
    static let recurringExpenses       = 5_000
    /// Transactions PDNG/OTHR à venir.
    static let upcomingTransactions    = 500
    /// Transactions pour la recherche globale.
    static let globalSearch            = 500
    /// Transactions passées pour le cache de clés de déduplication.
    static let pastTransactionKeys     = 3_000
    /// Snapshots portfolio (1 par jour = 365 jours suffisent pour les graphiques).
    static let portfolioSnapshots      = 365
    /// Âge maximum des snapshots portfolio conservés en base (en jours).
    static let portfolioSnapshotMaxAge = 730   // 2 ans
    /// Snapshots à conserver au minimum (même si anciens).
    static let portfolioSnapshotMinKept = 90
}

/// Helpers pour optimiser les requêtes SwiftData.
/// Centralise les prédicats fréquemment utilisés et impose des fetchLimit.
enum QueryOptimization {

    // MARK: - Transactions par période

    /// Fetch les transactions sur une période donnée avec un limit raisonnable.
    @MainActor
    static func fetchTransactions(
        context: ModelContext,
        from start: Date,
        to end: Date,
        limit: Int = 500,
        sortDescending: Bool = true
    ) -> [Transaction] {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end
            },
            sortBy: [SortDescriptor(\.date, order: sortDescending ? .reverse : .forward)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Fetch les transactions à venir (PDNG et/ou OTHR selon la banque), hors virements « VIR ».
    @MainActor
    static func fetchUpcomingTransactions(
        context: ModelContext,
        from today: Date = Calendar.current.startOfDay(for: Date()),
        limit: Int = 100
    ) -> [Transaction] {
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= today && !t.isHidden
                    && (t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR")
            },
            sortBy: [SortDescriptor(\.date)]
        )
        descriptor.fetchLimit = limit
        let raw = (try? context.fetch(descriptor)) ?? []
        return Array(raw.filter { !$0.isVirBankTransferLabel }.prefix(limit))
    }

    /// Fetch les dépenses récurrentes uniquement.
    @MainActor
    static func fetchRecurringExpenses(
        context: ModelContext,
        limit: Int = 200
    ) -> [Transaction] {
        // On over-fetch x3 car le prédicat SwiftData ne peut pas filtrer sur l'enum `type`
        // directement ; le filtrage .expense se fait en mémoire après le fetch, donc un
        // fetchLimit trop bas risquerait de ne pas ramener assez de dépenses.
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.isRecurrent && !t.isHidden
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit * 3
        let all = (try? context.fetch(descriptor)) ?? []
        return Array(all.filter { $0.type == .expense }.prefix(limit))
    }

    // MARK: - Catégories

    /// Fetch une catégorie par nom (fetchLimit 1 pour performance).
    @MainActor
    static func fetchCategory(named name: String, context: ModelContext) -> Category? {
        var descriptor = FetchDescriptor<Category>(
            predicate: #Predicate<Category> { $0.name == name }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    // MARK: - Comptes

    /// Fetch les comptes courants (non épargne, non masqués).
    @MainActor
    static func fetchCurrentAccounts(context: ModelContext) -> [Account] {
        let descriptor = FetchDescriptor<Account>(
            predicate: #Predicate<Account> { !$0.isHidden && !$0.isSavings },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Fetch les comptes épargne visibles.
    @MainActor
    static func fetchSavingsAccounts(context: ModelContext) -> [Account] {
        let descriptor = FetchDescriptor<Account>(
            predicate: #Predicate<Account> { $0.showInEpargneSection && !$0.isHidden },
            sortBy: [SortDescriptor(\.sortOrder)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    // MARK: - Snapshots

    /// Fetch les N derniers snapshots portefeuille.
    /// `limit = 0` signifie sans limite (fetch complet).
    @MainActor
    static func fetchPortfolioSnapshots(
        context: ModelContext,
        limit: Int = 365
    ) -> [PortfolioSnapshot] {
        var descriptor = FetchDescriptor<PortfolioSnapshot>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        if limit > 0 { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Fetch la dernière transaction (pour la date de sync).
    @MainActor
    static func fetchLatestTransaction(context: ModelContext) -> Transaction? {
        var descriptor = FetchDescriptor<Transaction>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    // MARK: - Pruning snapshots portfolio (#28)

    /// Supprime les snapshots portfolio trop anciens pour éviter une accumulation indéfinie.
    ///
    /// **Politique de rétention :**
    /// - Snapshots de plus de `FetchLimits.portfolioSnapshotMaxAge` jours → supprimés,
    ///   **sauf** si cela ferait descendre le total sous `FetchLimits.portfolioSnapshotMinKept`.
    /// - Un snapshot par jour est conservé (déduplication déjà gérée à l'insertion).
    ///
    /// À appeler lors d'un refresh portfolio ou en arrière-plan.
    @MainActor
    @discardableResult
    static func prunePortfolioSnapshots(context: ModelContext) -> Int {
        let all = fetchPortfolioSnapshots(context: context, limit: 0) // fetch sans limite
        guard all.count > FetchLimits.portfolioSnapshotMinKept else { return 0 }

        let cutoff = Calendar.current.date(
            byAdding: .day,
            value: -FetchLimits.portfolioSnapshotMaxAge,
            to: .now
        ) ?? .distantPast

        // Snapshots candidats à la suppression (anciens), triés du plus récent au plus ancien
        let toDelete = all
            .filter { $0.date < cutoff }
            .sorted { $0.date > $1.date }

        // Garantie : on conserve au minimum `portfolioSnapshotMinKept` snapshots
        let keepCount = max(0, all.count - FetchLimits.portfolioSnapshotMinKept)
        let effectiveDeletions = Array(toDelete.prefix(keepCount))

        for snapshot in effectiveDeletions {
            context.delete(snapshot)
        }

        if !effectiveDeletions.isEmpty {
            context.safeSave()
        }

        return effectiveDeletions.count
    }
}


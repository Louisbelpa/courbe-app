import Foundation
import SwiftData
import SwiftUI

/// ViewModel pour PortfolioView : gère l'état API Finary, les positions,
/// le résumé portefeuille, les snapshots, et la logique de rafraîchissement.
/// Les données SwiftData (@Query) restent dans la vue pour la réactivité.
@MainActor
@Observable
final class PortfolioViewModel {
    /// Injecté par la vue dans onAppear (car @StateObject ne supporte pas d'argument).
    var modelContext: ModelContext?

    // MARK: - État publié

    var finaryPositions: [String: [FinaryPosition]] = [:]
    var isFinaryLoading = false
    var portfolioSummary: FinaryAPIService.FinaryPortfolioSummary?
    var isSummaryLoading = false
    var selectedPeriod = "1w"
    var lastRefreshDate: Date?
    var selectedChartPoint: EvolutionChartPoint?
    var errorMessage: String?

    // MARK: - Init

    init() {
        self.lastRefreshDate = UserDefaults.standard.object(forKey: ProfileStore.defaultsKey("portfolioLastRefreshDate")) as? Date
    }

    // MARK: - Périodes

    let periods: [(label: String, value: String)] = [
        ("1j", "1d"), ("1s", "1w"), ("1m", "1m"), ("3m", "3m"), ("1a", "1y"), ("Max", "max")
    ]

    var portfolioPerformanceLabel: String {
        switch selectedPeriod {
        case "1d": return "Performance journalière"
        case "1w": return "Performance hebdo"
        case "1m": return "Performance mensuelle"
        case "3m": return "Performance 3 mois"
        case "1y": return "Performance annuelle"
        case "max": return "Performance globale"
        default: return "Performance"
        }
    }

    /// Périodes visibles en fonction des données disponibles.
    func visiblePeriods(snapshots: [PortfolioSnapshot], finaryTotal: Double) -> [(label: String, value: String)] {
        periods.filter { p in
            switch p.value {
            case "1d", "1w": return FinaryAPIService.hasStoredToken
            case "1m": return localEvolution(daysAgo: 30, snapshots: snapshots, finaryTotal: finaryTotal) != nil
            case "3m": return localEvolution(daysAgo: 90, snapshots: snapshots, finaryTotal: finaryTotal) != nil
            case "1y": return localEvolution(daysAgo: 365, snapshots: snapshots, finaryTotal: finaryTotal) != nil
            case "max": return !snapshots.isEmpty
            default: return false
            }
        }
    }

    // MARK: - Évolution locale

    func localEvolution(daysAgo: Int, snapshots: [PortfolioSnapshot], finaryTotal: Double) -> Double? {
        let targetDate = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        let tolerance: TimeInterval = 5 * 86_400
        guard let closest = snapshots.min(by: {
            abs($0.date.timeIntervalSince(targetDate)) < abs($1.date.timeIntervalSince(targetDate))
        }),
        abs(closest.date.timeIntervalSince(targetDate)) <= tolerance else { return nil }
        return finaryTotal - closest.total
    }

    func localPeriodEvolution(snapshots: [PortfolioSnapshot], finaryTotal: Double) -> Double? {
        switch selectedPeriod {
        case "1m":  return localEvolution(daysAgo: 30, snapshots: snapshots, finaryTotal: finaryTotal)
        case "3m":  return localEvolution(daysAgo: 90, snapshots: snapshots, finaryTotal: finaryTotal)
        case "1y":  return localEvolution(daysAgo: 365, snapshots: snapshots, finaryTotal: finaryTotal)
        case "max":
            guard let oldest = snapshots.first else { return nil }
            return finaryTotal - oldest.total
        default: return nil
        }
    }

    // MARK: - Chart Points

    struct PortfolioPoint: Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    func chartPoints(snapshots: [PortfolioSnapshot]) -> [PortfolioPoint] {
        guard !snapshots.isEmpty else { return [] }
        let cal = Calendar.current
        let days: Int? = {
            switch selectedPeriod {
            case "1d": return 2
            case "1w": return 7
            case "1m": return 30
            case "3m": return 90
            case "1y": return 365
            case "max": return nil
            default: return nil
            }
        }()
        let filtered: [PortfolioSnapshot]
        if let d = days, let start = cal.date(byAdding: .day, value: -d, to: Date()) {
            filtered = snapshots.filter { $0.date >= start }
        } else {
            filtered = snapshots
        }
        let points = filtered.map { PortfolioPoint(date: $0.date, value: $0.total) }
        return points.count >= 2 ? points : []
    }

    // MARK: - Chargement API

    /// Délai minimal entre deux rafraîchissements automatiques à l'affichage de l'onglet.
    private static let autoRefreshInterval: TimeInterval = 5 * 60

    /// True si l'onglet doit se rafraîchir tout seul en apparaissant (jamais rafraîchi ou > 5 min).
    var shouldAutoRefresh: Bool {
        guard !isRefreshing else { return false }
        guard let last = lastRefreshDate else { return true }
        return Date().timeIntervalSince(last) > Self.autoRefreshInterval
    }

    private var isRefreshing = false

    /// Rafraîchit les soldes des comptes Finary (SwiftData), puis positions et résumé, et enregistre
    /// le snapshot du jour avec le total **post-sync** (avant : seul l'écran Connexion → Finary
    /// mettait à jour `FinaryAccount.balance`, la Bourse affichait des soldes périmés).
    func refreshAll(accounts: [Account], snapshots: [PortfolioSnapshot]) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if FinaryAPIService.hasStoredToken, let modelContext {
            _ = await FinaryAPIService.refreshJWT()
            if case .failure(let err) = await FinaryAPIService.syncAccounts(modelContext: modelContext) {
                AppLogger.api.warning("Bourse : sync des soldes Finary échouée — \(err.errorDescription ?? "inconnue", privacy: .public)")
            }
        }

        let visibleFinaryAccounts = currentVisibleFinaryAccounts()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadFinaryPositions(visibleAccounts: visibleFinaryAccounts) }
            group.addTask { await self.loadPortfolioSummary() }
        }
        saveSnapshotIfNeeded(
            finaryTotal: visibleFinaryAccounts.reduce(0) { $0 + $1.balance },
            snapshots: snapshots,
            accounts: accounts,
            visibleFinaryAccounts: visibleFinaryAccounts
        )
        let now = Date()
        lastRefreshDate = now
        UserDefaults.standard.set(now, forKey: ProfileStore.defaultsKey("portfolioLastRefreshDate"))
    }

    /// Comptes Finary d'investissement visibles, relus depuis SwiftData (reflète la sync qui vient d'avoir lieu).
    private func currentVisibleFinaryAccounts() -> [FinaryAccount] {
        let all = (try? modelContext?.fetch(FetchDescriptor<FinaryAccount>())) ?? []
        return all.filter { !$0.isHidden && $0.isInvestment }
    }

    func loadPortfolioSummary() async {
        guard FinaryAPIService.hasStoredToken, selectedPeriod != "max" else { return }
        isSummaryLoading = true
        defer { isSummaryLoading = false }
        if case .success(let summary) = await FinaryAPIService.fetchPortfolioSummary(period: selectedPeriod) {
            portfolioSummary = summary
        }
    }

    func loadFinaryPositions(visibleAccounts: [FinaryAccount]) async {
        guard FinaryAPIService.hasStoredToken, !visibleAccounts.isEmpty else { return }
        isFinaryLoading = true
        defer { isFinaryLoading = false }

        typealias ResultTuple = (id: String, positions: [FinaryPosition], upnl: Double?, buyingValue: Double?)
        let results: [ResultTuple] = await withTaskGroup(of: ResultTuple?.self) { group in
            for account in visibleAccounts {
                group.addTask {
                    let result = await FinaryAPIService.fetchSecurities(accountId: account.id)
                    if case .success(let r) = result {
                        return (account.id, r.positions, r.accountUpnl, r.accountBuyingValue)
                    }
                    return nil
                }
            }
            var collected: [ResultTuple] = []
            for await item in group {
                if let item = item { collected.append(item) }
            }
            return collected
        }

        for item in results {
            finaryPositions[item.id] = item.positions
            if let acc = visibleAccounts.first(where: { $0.id == item.id }) {
                if item.upnl != nil || item.buyingValue != nil {
                    acc.upnl = item.upnl
                    acc.buyingValue = item.buyingValue
                }
            }
        }
        if results.contains(where: { $0.upnl != nil || $0.buyingValue != nil }) {
            modelContext?.safeSave()
        }
    }

    // MARK: - Snapshots

    func saveSnapshotIfNeeded(
        finaryTotal: Double,
        snapshots: [PortfolioSnapshot],
        accounts: [Account],
        visibleFinaryAccounts: [FinaryAccount]
    ) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)

        if finaryTotal > 0 {
            let alreadySaved = snapshots.contains { cal.isDate($0.date, inSameDayAs: today) }
            
            // Si c'est le TOUT PREMIER sync, on crée un point historique à J-7 pour avoir un graphique tout de suite
            if snapshots.isEmpty, let summary = portfolioSummary, let evolution = summary.investmentPeriodEvolution {
                let weekAgo = cal.date(byAdding: .day, value: -7, to: today) ?? today
                modelContext?.insert(PortfolioSnapshot(date: weekAgo, finaryTotal: finaryTotal - evolution, powensTotal: 0))
            }
            
            if !alreadySaved {
                modelContext?.insert(PortfolioSnapshot(date: today, finaryTotal: finaryTotal, powensTotal: 0))
            }
        }

        // Épargne globale (livrets + Finary)
        let savingsAccounts = accounts.filter {
            $0.showInEpargneSection && !$0.isHidden
            && ($0.finaryAccountId == nil || $0.isSavings)
        }
        let totalEpargne = savingsAccounts.reduce(0) { $0 + $1.balance } + finaryTotal
        if totalEpargne > 0 {
            var epargneDescriptor = FetchDescriptor<EpargneSnapshot>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            epargneDescriptor.fetchLimit = 5
            let recent = (try? modelContext?.fetch(epargneDescriptor)) ?? []
            let alreadySavedEpargne = recent.contains { cal.isDate($0.date, inSameDayAs: today) }
            
            // Idem pour l'épargne globale : backfill à J-7
            if recent.isEmpty, let summary = portfolioSummary, let evolution = summary.investmentPeriodEvolution {
                let weekAgo = cal.date(byAdding: .day, value: -7, to: today) ?? today
                modelContext?.insert(EpargneSnapshot(date: weekAgo, total: totalEpargne - evolution))
            }

            if !alreadySavedEpargne {
                modelContext?.insert(EpargneSnapshot(date: today, total: totalEpargne))
            }
        }

        modelContext?.safeSave()
    }

    // MARK: - Helpers

    func allocationLabel(for account: FinaryAccount) -> String {
        if let bank = account.bankName, !bank.isEmpty { return bank }
        let t = (account.accountType ?? "").uppercased()
        if t.contains("PEA") { return "PEA" }
        if t.contains("CTO") { return "CTO" }
        if t.contains("PER") || t.contains("PEE") { return "PER" }
        return account.name.prefix(8).trimmingCharacters(in: .whitespaces) + (account.name.count > 8 ? "…" : "")
    }
}

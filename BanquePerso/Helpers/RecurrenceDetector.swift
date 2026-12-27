import Foundation
import SwiftData

/// Détecte automatiquement les transactions récurrentes.
/// Analyse les transactions passées pour trouver celles qui reviennent
/// chaque mois (même marchand, montant ±5%) et propose de les marquer récurrentes.
@MainActor
enum RecurrenceDetector {

    struct RecurrenceSuggestion: Identifiable {
        /// Identifiant stable (liste des UUID triés).
        let id: String
        let merchant: String
        let averageAmount: Double
        let frequency: RecurrenceFrequency
        let occurrences: Int
        let lastDate: Date
        /// Les transactions matchées (pour les marquer en lot).
        let transactionIDs: [UUID]
        /// True si toutes les transactions de ce groupe sont déjà marquées récurrentes.
        let isAlreadyRecurring: Bool

        fileprivate init(
            merchant: String,
            averageAmount: Double,
            frequency: RecurrenceFrequency,
            occurrences: Int,
            lastDate: Date,
            transactionIDs: [UUID],
            isAlreadyRecurring: Bool
        ) {
            self.transactionIDs = transactionIDs
            self.id = transactionIDs.map(\.uuidString).sorted().joined(separator: "-")
            self.merchant = merchant
            self.averageAmount = averageAmount
            self.frequency = frequency
            self.occurrences = occurrences
            self.lastDate = lastDate
            self.isAlreadyRecurring = isAlreadyRecurring
        }
    }

    struct DetectionResult {
        /// Charges déjà marquées récurrentes dans l'app.
        let existing: [RecurrenceSuggestion]
        /// Nouvelles suggestions (non encore marquées).
        let suggestions: [RecurrenceSuggestion]
    }

    /// Analyse les transactions des 6 derniers mois.
    /// Retourne les charges existantes (déjà récurrentes) ET les nouvelles suggestions.
    static func detectAll(context: ModelContext) -> DetectionResult {
        let sixMonthsAgo = Calendar.current.date(byAdding: .month, value: -6, to: Date()) ?? Date()
        let allTransactions = QueryOptimization.fetchTransactions(
            context: context,
            from: sixMonthsAgo,
            to: Date(),
            limit: 3000,
            sortDescending: false
        ).filter { !$0.isHidden && $0.type == .expense }

        // --- Charges déjà récurrentes ---
        let recurringTx = allTransactions.filter { $0.isRecurrent }
        let existing = buildSuggestions(from: recurringTx, isAlreadyRecurring: true)

        // --- Nouvelles suggestions ---
        // Exclure les transactions déjà récurrentes ET les marchands déjà identifiés comme récurrents
        let existingMerchantKeys = Set(recurringTx.map { normalizeMerchant($0.merchant.isEmpty ? $0.note : $0.merchant) })
        let nonRecurring = allTransactions.filter { tx in
            guard !tx.isRecurrent else { return false }
            let key = normalizeMerchant(tx.merchant.isEmpty ? tx.note : tx.merchant)
            return !existingMerchantKeys.contains(key)
        }
        let suggestions = buildSuggestions(from: nonRecurring, isAlreadyRecurring: false)

        return DetectionResult(
            existing: existing.sorted { $0.averageAmount > $1.averageAmount },
            suggestions: suggestions.sorted { $0.occurrences > $1.occurrences }
        )
    }

    /// Ancien point d'entrée pour compatibilité — retourne uniquement les nouvelles suggestions.
    static func detectRecurrences(context: ModelContext) -> [RecurrenceSuggestion] {
        detectAll(context: context).suggestions
    }

    /// Marque toutes les transactions d'une suggestion comme récurrentes.
    static func applySuggestion(_ suggestion: RecurrenceSuggestion, context: ModelContext) {
        applySuggestions([suggestion], context: context)
    }

    /// Applique plusieurs suggestions en une seule sauvegarde.
    static func applySuggestions(_ suggestions: [RecurrenceSuggestion], context: ModelContext) {
        guard !suggestions.isEmpty else { return }
        var freqById: [UUID: String] = [:]
        for s in suggestions {
            for id in s.transactionIDs {
                freqById[id] = s.frequency.rawValue
            }
        }
        var descriptor = FetchDescriptor<Transaction>()
        descriptor.fetchLimit = 5000
        guard let allTx = try? context.fetch(descriptor) else { return }
        for tx in allTx {
            guard let raw = freqById[tx.id] else { continue }
            tx.isRecurrent = true
            tx.recurrenceFrequencyRaw = raw
        }
        context.safeSave()
    }

    // MARK: - Private

    private static func buildSuggestions(from transactions: [Transaction], isAlreadyRecurring: Bool) -> [RecurrenceSuggestion] {
        var grouped: [String: [Transaction]] = [:]
        for tx in transactions {
            let key = normalizeMerchant(tx.merchant.isEmpty ? tx.note : tx.merchant)
            guard !key.isEmpty, key.count >= 3 else { continue }
            grouped[key, default: []].append(tx)
        }

        var results: [RecurrenceSuggestion] = []

        for (_, txs) in grouped {
            // Pour les charges existantes, on regroupe dès 1 transaction.
            // Pour les nouvelles, il faut au moins 3 occurrences.
            let minCount = isAlreadyRecurring ? 1 : 3
            guard txs.count >= minCount else { continue }

            if isAlreadyRecurring {
                // Regrouper par fréquence déjà définie
                let byFreq = Dictionary(grouping: txs) { $0.recurrenceFrequency ?? .monthly }
                for (freq, group) in byFreq {
                    let avg = group.reduce(0) { $0 + $1.amount } / Double(group.count)
                    let last = group.last
                    let displayMerchant = (last?.merchant.isEmpty == false)
                        ? (last?.merchant ?? "")
                        : (last?.note ?? "")
                    results.append(RecurrenceSuggestion(
                        merchant: displayMerchant,
                        averageAmount: avg,
                        frequency: freq,
                        occurrences: group.count,
                        lastDate: group.last?.date ?? Date(),
                        transactionIDs: group.map(\.id),
                        isAlreadyRecurring: true
                    ))
                }
            } else {
                let amountGroups = groupByAmount(txs, tolerance: 0.05)
                for group in amountGroups {
                    guard group.count >= 3 else { continue }
                    if let frequency = detectFrequency(group) {
                        let avg = group.reduce(0) { $0 + $1.amount } / Double(group.count)
                        let lastTx = group.last
                        let displayMerchant = (lastTx?.merchant.isEmpty == false)
                            ? (lastTx?.merchant ?? "")
                            : (lastTx?.note ?? "")
                        results.append(RecurrenceSuggestion(
                            merchant: displayMerchant,
                            averageAmount: avg,
                            frequency: frequency,
                            occurrences: group.count,
                            lastDate: group.last?.date ?? Date(),
                            transactionIDs: group.map(\.id),
                            isAlreadyRecurring: false
                        ))
                    }
                }
            }
        }

        return results
    }

    private static func normalizeMerchant(_ raw: String) -> String {
        raw.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    /// Regroupe les transactions dont le montant est similaire (±tolerance%).
    /// Tri par montant puis groupement linéaire O(n log n).
    private static func groupByAmount(_ txs: [Transaction], tolerance: Double) -> [[Transaction]] {
        guard !txs.isEmpty else { return [] }
        let sorted = txs.sorted { $0.amount < $1.amount }
        var groups: [[Transaction]] = []
        var currentGroup: [Transaction] = [sorted[0]]
        var groupRepresentative = sorted[0].amount

        for i in 1..<sorted.count {
            let tx = sorted[i]
            let maxVal = max(tx.amount, groupRepresentative, 1)
            if abs(tx.amount - groupRepresentative) / maxVal <= tolerance {
                currentGroup.append(tx)
            } else {
                groups.append(currentGroup.sorted { $0.date < $1.date })
                currentGroup = [tx]
                groupRepresentative = tx.amount
            }
        }
        groups.append(currentGroup.sorted { $0.date < $1.date })
        return groups
    }

    /// Détecte la fréquence (mensuelle, hebdo, trimestrielle) à partir des intervalles entre dates.
    private static func detectFrequency(_ txs: [Transaction]) -> RecurrenceFrequency? {
        guard txs.count >= 3 else { return nil }
        let sorted = txs.sorted { $0.date < $1.date }
        var intervals: [Int] = []
        for i in 1..<sorted.count {
            let days = Calendar.current.dateComponents([.day], from: sorted[i-1].date, to: sorted[i].date).day ?? 0
            intervals.append(days)
        }
        guard !intervals.isEmpty else { return nil }
        let avgInterval = Double(intervals.reduce(0, +)) / Double(intervals.count)

        if avgInterval >= 25 && avgInterval <= 38 { return .monthly }
        if avgInterval >= 5 && avgInterval <= 9 { return .weekly }
        if avgInterval >= 80 && avgInterval <= 100 { return .quarterly }
        return nil
    }
}

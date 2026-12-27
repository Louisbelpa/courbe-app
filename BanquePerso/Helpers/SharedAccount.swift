import Foundation
import SwiftData

/// Partage d'un compte joint entre deux personnes : noms, part de chacune, versements attribués à la main.
struct SharedAccountConfig: Codable, Equatable {
    enum Owner: String, Codable, CaseIterable {
        case first, second
        /// Remboursement, intérêts… : ne compte pour personne.
        case ignored
    }

    var firstName = ""
    var secondName = ""
    /// Part de la première personne, en pourcentage.
    var firstPercent = 50
    /// Libellé normalisé du versement → personne.
    var assignments: [String: Owner] = [:]

    var isReady: Bool {
        ![firstName, secondName].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: Persistance

    static let baseKey = "sharedAccountConfig"

    static func load(profileId: UUID) -> SharedAccountConfig {
        guard let data = UserDefaults.standard.data(forKey: ProfileStore.defaultsKey(baseKey, profileId: profileId)) else {
            return SharedAccountConfig()
        }
        do {
            return try JSONDecoder().decode(SharedAccountConfig.self, from: data)
        } catch {
            AppLogger.data.error("SharedAccountConfig: décodage impossible — \(error.localizedDescription)")
            return SharedAccountConfig()
        }
    }

    func save(profileId: UUID) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(self), forKey: ProfileStore.defaultsKey(Self.baseKey, profileId: profileId))
        } catch {
            AppLogger.data.error("SharedAccountConfig: encodage impossible — \(error.localizedDescription)")
        }
    }

    // MARK: Attribution

    /// Choix manuel, sinon nom de la personne retrouvé dans le libellé (sans ambiguïté).
    func owner(ofLabel label: String) -> Owner? {
        if let chosen = assignments[label] { return chosen }
        let words = Set(label.components(separatedBy: " "))
        func mentions(_ name: String) -> Bool {
            let parts = RecurringChargeMatching.normalizeLabel(name).components(separatedBy: " ").filter { $0.count >= 3 }
            return !parts.isEmpty && parts.allSatisfy { words.contains($0) }
        }
        switch (mentions(firstName), mentions(secondName)) {
        case (true, false): return .first
        case (false, true): return .second
        default: return nil
        }
    }
}

/// Versements d'un même émetteur sur la période.
struct SharedDeposit: Identifiable, Equatable, Sendable {
    let label: String
    let name: String
    let total: Double
    let count: Int
    var id: String { label }

    static func load(container: ModelContainer, since start: Date) async -> [SharedDeposit] {
        await Task.detached(priority: .userInitiated) {
            var descriptor = FetchDescriptor<Transaction>(
                predicate: #Predicate<Transaction> { $0.date >= start && !$0.isHidden },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 6_000
            let transactions: [Transaction]
            do {
                transactions = try ModelContext(container).fetch(descriptor)
            } catch {
                AppLogger.data.error("SharedDeposit: lecture impossible — \(error.localizedDescription)")
                return []
            }
            // Un retrait du livret commun n'est un versement de personne.
            let incomes = transactions.filter { $0.countsAsIncomeInTotals && !$0.isPendingBankBooking && !$0.isSavingsWithdrawal }
            return Dictionary(grouping: incomes, by: RecurringChargeMatching.recurringNormalizedLabel)
                .map { label, group in
                    SharedDeposit(label: label, name: group[0].listDisplayTitle, total: group.reduce(0) { $0 + $1.amount }, count: group.count)
                }
                .sorted { $0.total > $1.total }
        }.value
    }
}

struct SharedSettlement: Equatable {
    let firstTotal: Double
    let secondTotal: Double
    /// Positif : la seconde personne doit ce montant à la première. Négatif : l'inverse.
    let secondOwesFirst: Double

    var isBalanced: Bool { abs(secondOwesFirst) < 0.5 }

    /// Chacun aurait dû verser sa part du total ; l'écart se règle directement entre les deux personnes.
    init(deposits: [SharedDeposit], config: SharedAccountConfig) {
        func total(_ owner: SharedAccountConfig.Owner) -> Double {
            deposits.filter { config.owner(ofLabel: $0.label) == owner }.reduce(0) { $0 + $1.total }
        }
        firstTotal = total(.first)
        secondTotal = total(.second)
        let firstShare = (firstTotal + secondTotal) * Double(config.firstPercent) / 100
        secondOwesFirst = ((firstTotal - firstShare) * 100).rounded() / 100
    }
}

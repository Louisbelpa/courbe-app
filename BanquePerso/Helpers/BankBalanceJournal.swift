import Foundation

/// Relevés du solde bancaire réel (API Enable Banking), scopés par profil.
///
/// La banque ne fournit pas le solde après chaque opération (`balance_after_transaction` vide) :
/// ces relevés sont la seule source exacte pour retrouver le solde juste avant un salaire (reliquat).
/// Irremplaçables → inclus dans la sauvegarde (`BackupService`).
enum BankBalanceJournal {
    struct Entry: Codable, Equatable {
        /// Moment auquel le solde est valable (fin de la date de référence bancaire si fournie).
        let date: Date
        let balance: Double
    }

    static let baseKey = "bankBalanceJournal"
    /// ~2 ans à quelques relevés par jour.
    private static let maxEntries = 2000
    /// Solde inchangé : un nouveau relevé au plus toutes les 6 h.
    private static let minIntervalForSameBalance: TimeInterval = 6 * 3600
    private static let lock = NSLock()

    private static func key(_ profileId: UUID) -> String {
        ProfileStore.defaultsKey(baseKey, profileId: profileId)
    }

    /// Relevés triés du plus ancien au plus récent.
    static func entries(profileId: UUID) -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key(profileId)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    static func record(_ balance: Double, at date: Date = Date(), profileId: UUID) {
        lock.lock()
        defer { lock.unlock() }
        var list = entries(profileId: profileId)
        if let last = list.last {
            if date < last.date { return }
            if abs(last.balance - balance) < 0.005, date.timeIntervalSince(last.date) < minIntervalForSameBalance { return }
        }
        list.append(Entry(date: date, balance: balance))
        if list.count > maxEntries { list.removeFirst(list.count - maxEntries) }
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(list), forKey: key(profileId))
        } catch {
            AppLogger.data.error("BankBalanceJournal: encodage impossible — \(error.localizedDescription)")
        }
    }

    static func clear(profileId: UUID) {
        UserDefaults.standard.removeObject(forKey: key(profileId))
    }
}

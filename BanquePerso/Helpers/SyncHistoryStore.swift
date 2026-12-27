import Foundation

/// Entrée dans l'historique des synchronisations.
struct SyncHistoryEntry: Codable, Identifiable {
    var id: UUID = UUID()
    let date: Date
    let imported: Int
    let durationSeconds: Double
    let succeeded: Bool
    /// "auto" (retour premier plan) ou "pull" (pull-to-refresh manuel).
    let trigger: String
}

enum SyncHistoryStore {

    private static let maxEntries = 15

    private static func storeKey(profileId: UUID) -> String {
        ProfileStore.defaultsKey("syncHistory", profileId: profileId)
    }

    static func load(profileId: UUID) -> [SyncHistoryEntry] {
        guard
            let data = UserDefaults.standard.data(forKey: storeKey(profileId: profileId)),
            let decoded = try? JSONDecoder().decode([SyncHistoryEntry].self, from: data)
        else { return [] }
        return decoded
    }

    static func append(_ entry: SyncHistoryEntry, profileId: UUID) {
        var history = load(profileId: profileId)
        history.insert(entry, at: 0)
        if history.count > maxEntries { history = Array(history.prefix(maxEntries)) }
        guard let data = try? JSONEncoder().encode(history) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(profileId: profileId))
    }
}

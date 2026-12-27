import Foundation

/// Règle d'équivalence libellé PDNG/OTHR ↔ BOOK définie manuellement par l'utilisateur.
/// Permet de reconnaître des cas que le Jaccard automatique ne détecte pas
/// (ex. wording complètement différent entre pending et booked).
struct CustomLabelEquivalence: Codable, Identifiable {
    var id: UUID = UUID()
    /// Clé normalisée (DashboardViewModel.normalizedLabelKey) du libellé PDNG/OTHR.
    let pendingNormalizedKey: String
    /// Clé normalisée du libellé BOOK correspondant.
    let bookedNormalizedKey: String
    let createdAt: Date
    /// Titres d'affichage (non utilisés pour le matching, uniquement pour l'UI).
    let pendingDisplayTitle: String
    let bookedDisplayTitle: String
}

enum CustomEquivalenceStore {

    private static func storeKey(profileId: UUID) -> String {
        ProfileStore.defaultsKey("customPendingBookEquivalences", profileId: profileId)
    }

    static func load(profileId: UUID) -> [CustomLabelEquivalence] {
        guard
            let data = UserDefaults.standard.data(forKey: storeKey(profileId: profileId)),
            let decoded = try? JSONDecoder().decode([CustomLabelEquivalence].self, from: data)
        else { return [] }
        return decoded
    }

    static func add(_ rule: CustomLabelEquivalence, profileId: UUID) {
        var existing = load(profileId: profileId)
        guard !existing.contains(where: {
            $0.pendingNormalizedKey == rule.pendingNormalizedKey &&
            $0.bookedNormalizedKey == rule.bookedNormalizedKey
        }) else { return }
        existing.append(rule)
        persist(existing, profileId: profileId)
    }

    static func remove(id: UUID, profileId: UUID) {
        var existing = load(profileId: profileId)
        existing.removeAll { $0.id == id }
        persist(existing, profileId: profileId)
    }

    static func matches(pendingKey: String, bookedKey: String, profileId: UUID) -> Bool {
        load(profileId: profileId).contains {
            $0.pendingNormalizedKey == pendingKey && $0.bookedNormalizedKey == bookedKey
        }
    }

    private static func persist(_ rules: [CustomLabelEquivalence], profileId: UUID) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(profileId: profileId))
    }
}

import Foundation

/// Stocke le nom du titulaire du compte courant (prénom + nom) par profil.
///
/// Utilisé pour détecter automatiquement les virements Livret A qui apparaissent sous la
/// forme **"VIR DE [prénom] [nom]"** dans les relevés bancaires. L'utilisateur renseigne
/// son nom dans les réglages afin que la feature soit portable (aucun nom codé en dur).
///
/// **Migration** : si le champ est vide (utilisateurs existants), la détection par nom
/// est simplement ignorée — les virements sont tout de même détectés via `debitedFromManualAccountId`
/// (comptes manuels) ou les mots-clés génériques (livret, ldd, etc.).
enum SavingsOwnerStore {

    static let key = "savingsOwnerName"

    // MARK: - Accès profil actif

    /// Nom du titulaire pour le profil actif (nil si non configuré ou vide).
    static var ownerName: String? {
        get { ownerName(for: ProfileStore.shared.activeProfile.id) }
        set { setOwnerName(newValue, for: ProfileStore.shared.activeProfile.id) }
    }

    // MARK: - Accès par profil

    static func ownerName(for profileId: UUID) -> String? {
        let raw = UserDefaults.standard.string(
            forKey: ProfileStore.defaultsKey(key, profileId: profileId)
        ) ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func setOwnerName(_ name: String?, for profileId: UUID) {
        UserDefaults.standard.set(
            name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            forKey: ProfileStore.defaultsKey(key, profileId: profileId)
        )
    }

    // MARK: - Détection

    /// Retourne true si le texte contient tous les mots du nom du titulaire
    /// **et** le marqueur "vir de" (virement entrant depuis son propre compte).
    ///
    /// Si aucun nom n'est configuré pour ce profil, retourne toujours false
    /// (pas de faux positifs).
    static func isOwnerIncomingTransfer(text: String) -> Bool {
        isOwnerIncomingTransfer(text: text, profileId: ProfileStore.shared.activeProfile.id)
    }

    static func isOwnerIncomingTransfer(text: String, profileId: UUID) -> Bool {
        guard let name = ownerName(for: profileId), !name.isEmpty else { return false }
        let normalizedText = text
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
        guard normalizedText.contains("vir de") else { return false }
        let nameParts = name
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        return !nameParts.isEmpty && nameParts.allSatisfy { normalizedText.contains($0) }
    }
}

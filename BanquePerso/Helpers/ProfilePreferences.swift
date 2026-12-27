import SwiftUI

// MARK: - ProfilePreferences
//
// Préférences UI : maskAmounts est **global** (tous les profils). Apparence / thème restent par profil.
// Remplace @AppStorage("maskAmounts"), @AppStorage("appearanceMode") et @AppStorage(ThemeStore.key)
// dans toutes les vues. Injecté comme @EnvironmentObject depuis BanquePersoApp.
//
// Migration : masquage — anciennes clés maskAmounts_<uuid> → une seule clé maskAmounts.

@MainActor
@Observable
final class ProfilePreferences {

    // MARK: - UserDefaults keys

    private enum Keys {
        static let maskAmounts = "maskAmounts"
        static let maskAmountsLegacyMigrationDone = "maskAmounts.legacyMigrationDone"
        static let appearanceModeGlobal = "appearanceMode"
        static func appearanceMode(_ id: UUID) -> String { "appearanceMode_\(id)" }
        static func theme(_ id: UUID) -> String { "\(ThemeStore.key)_\(id)" }
    }

    // MARK: - Published properties

    /// Masquage des montants : **identique pour tous les profils** (clé UserDefaults `maskAmounts`).
    var maskAmounts: Bool = false {
        didSet {
            guard !suppressPersistence else { return }
            UserDefaults.standard.set(maskAmounts, forKey: Keys.maskAmounts)
        }
    }

    var appearanceMode: Int = 0 {
        didSet { save(appearanceMode, forKey: Keys.appearanceModeGlobal) }
    }

    var themeRaw: String = AccentTheme.foret.rawValue {
        didSet {
            save(themeRaw, forKey: ThemeStore.key)
            // Maintient ThemeStore.current synchronisé pour le code qui le lirait directement.
            ThemeStore.current = AccentTheme.resolve(themeRaw)
        }
    }

    // MARK: - Private state

    private var profileId: UUID = UUID()
    /// Évite d’écrire / resynchroniser le widget pendant `load(for:)`.
    private var suppressPersistence = false

    // MARK: - Load / switch profile

    /// Charge les préférences du profil donné.
    /// À appeler au démarrage et à chaque changement de profil actif.
    func load(for profileId: UUID) {
        // Important : mettre à jour profileId AVANT de toucher les @Published,
        // sinon didSet sauvegarderait sous l’ancien profil.
        suppressPersistence = true
        self.profileId = profileId
        let ud = UserDefaults.standard
        let pid = profileId.uuidString

        // maskAmounts (global) — migration one-shot depuis les clés per-profil legacy
        if ud.object(forKey: Keys.maskAmounts) != nil {
            maskAmounts = ud.bool(forKey: Keys.maskAmounts)
        } else if !ud.bool(forKey: Keys.maskAmountsLegacyMigrationDone) {
            let anyLegacy = ud.bool(forKey: "maskAmounts_\(pid)")
            maskAmounts = anyLegacy
            ud.set(anyLegacy, forKey: Keys.maskAmounts)
            ud.set(true, forKey: Keys.maskAmountsLegacyMigrationDone)
        }

        // appearanceMode
        if ud.object(forKey: Keys.appearanceMode(profileId)) != nil {
            appearanceMode = ud.integer(forKey: Keys.appearanceMode(profileId))
        } else {
            appearanceMode = ud.integer(forKey: Keys.appearanceModeGlobal) // migration
        }

        // themeRaw
        if ud.object(forKey: Keys.theme(profileId)) != nil {
            themeRaw = ud.string(forKey: Keys.theme(profileId)) ?? AccentTheme.foret.rawValue
        } else {
            themeRaw = ud.string(forKey: ThemeStore.key) ?? AccentTheme.foret.rawValue // migration
        }

        suppressPersistence = false
    }

    // MARK: - Helpers

    var colorScheme: ColorScheme? {
        switch appearanceMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var currentTheme: AccentTheme {
        AccentTheme.resolve(themeRaw)
    }

    /// Lit le thème persisté pour un profil (mêmes clés que `load(for:)`), sans muter l’objet global.
    /// Utilisé pour l’accueil multi-profils : chaque page garde sa palette pendant un swipe.
    static func readAccentTheme(for profileId: UUID) -> AccentTheme {
        let ud = UserDefaults.standard
        #if DEBUG
        // Captures d'écran automatiques : essayer un thème sans toucher à celui du profil.
        if let forced = ud.string(forKey: "courbeTheme") { return AccentTheme.resolve(forced) }
        #endif
        let raw: String
        if ud.object(forKey: Keys.theme(profileId)) != nil {
            raw = ud.string(forKey: Keys.theme(profileId)) ?? AccentTheme.foret.rawValue
        } else {
            raw = ud.string(forKey: ThemeStore.key) ?? AccentTheme.foret.rawValue
        }
        return AccentTheme.resolve(raw)
    }

    // MARK: - Persistence

    private func save(_ value: Int, forKey base: String) {
        UserDefaults.standard.set(value, forKey: "\(base)_\(profileId.uuidString)")
    }

    private func save(_ value: String, forKey base: String) {
        UserDefaults.standard.set(value, forKey: "\(base)_\(profileId.uuidString)")
    }
}

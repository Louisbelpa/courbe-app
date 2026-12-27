import Foundation
import Security

/// Stockage sécurisé dans le Keychain.
enum KeychainHelper {
    private static let defaultAccessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    // MARK: - In-memory cache (invalidated on write/delete)

    private static var cache: [String: Data] = [:]

    private static func cacheKey(_ service: String, _ account: String) -> String {
        "\(service):\(account)"
    }

    // MARK: - Generic helpers

    private static func save(service: String, account: String, data: Data) -> Bool {
        cache[cacheKey(service, account)] = nil
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: defaultAccessibility,
            kSecValueData as String:   data
        ]
        SecItemDelete(query as CFDictionary)
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    private static func load(service: String, account: String) -> Data? {
        let key = cacheKey(service, account)
        if let cached = cache[key] { return cached }
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String:  true,
            kSecMatchLimit as String:  kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        let data = result as? Data
        if let data { cache[key] = data }
        return data
    }

    private static func delete(service: String, account: String) -> Bool {
        cache[cacheKey(service, account)] = nil
        let query: [String: Any] = [
            kSecClass as String:       kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Finary JWT (isolé par profil)

    private static let finaryService   = "com.perso.BanquePerso.finary"
    /// Ancienne clé globale (avant isolation par profil) — utilisée uniquement pour la migration.
    private static let finaryLegacyKey = "jwt"
    private static let finaryJWTPrefix = "jwt_"

    private static let finaryMigrationLock = NSLock()
    /// Persiste entre les relances pour éviter de rejouer la migration si l'app est tuée.
    private static let finaryMigrationDoneDefaultsKey = "KeychainHelper.finaryJWTMigrationDone"

    /// Sauvegarde le JWT Finary pour le profil actif.
    @discardableResult
    static func saveFinaryJWT(_ jwt: String) -> Bool {
        saveFinaryJWT(jwt, profileId: currentProfileId)
    }

    /// Sauvegarde le JWT Finary pour un profil donné.
    @discardableResult
    static func saveFinaryJWT(_ jwt: String, profileId: String) -> Bool {
        guard let data = jwt.data(using: .utf8) else { return false }
        return save(service: finaryService, account: finaryJWTPrefix + profileId, data: data)
    }

    /// Charge le JWT Finary pour le profil actif.
    /// Migre automatiquement depuis l'ancienne clé globale si nécessaire (une seule fois).
    static func loadFinaryJWT() -> String? {
        loadFinaryJWT(profileId: currentProfileId)
    }

    /// Charge le JWT Finary pour un profil donné, avec migration lazy depuis l'ancienne clé globale.
    static func loadFinaryJWT(profileId: String) -> String? {
        // 1. Cherche la clé per-profil
        if let data = load(service: finaryService, account: finaryJWTPrefix + profileId),
           let token = String(data: data, encoding: .utf8), !token.isEmpty {
            return token
        }
        // 2. Migration depuis l'ancienne clé globale (une seule fois par profil)
        return migrateLegacyFinaryJWTIfNeeded(to: profileId)
    }

    /// Supprime le JWT Finary pour le profil actif.
    @discardableResult
    static func deleteFinaryJWT() -> Bool {
        deleteFinaryJWT(profileId: currentProfileId)
    }

    /// Supprime le JWT Finary pour un profil donné.
    @discardableResult
    static func deleteFinaryJWT(profileId: String) -> Bool {
        delete(service: finaryService, account: finaryJWTPrefix + profileId)
    }

    /// Copie l'ancienne entrée globale vers le profil cible, puis supprime l'ancienne entrée.
    /// Atomicité : on vérifie que la nouvelle entrée est bien sauvegardée avant de supprimer.
    /// Un flag UserDefaults évite de rejouer cette logique après une relance d'app.
    private static func migrateLegacyFinaryJWTIfNeeded(to profileId: String) -> String? {
        finaryMigrationLock.lock()
        defer { finaryMigrationLock.unlock() }

        // Déjà migré (persisté entre les relances)
        if UserDefaults.standard.bool(forKey: finaryMigrationDoneDefaultsKey) { return nil }

        guard let legacyData = load(service: finaryService, account: finaryLegacyKey),
              let legacyToken = String(data: legacyData, encoding: .utf8),
              !legacyToken.isEmpty else {
            // Pas de clé legacy → migration terminée
            UserDefaults.standard.set(true, forKey: finaryMigrationDoneDefaultsKey)
            return nil
        }

        // Phase 1 : écriture dans le nouveau compte
        let writeSuccess = save(service: finaryService, account: finaryJWTPrefix + profileId, data: legacyData)
        guard writeSuccess else { return legacyToken } // Écriture échouée, on retourne quand même le token

        // Phase 2 : vérification que la donnée est bien lisible avant suppression
        let verify = load(service: finaryService, account: finaryJWTPrefix + profileId)
        guard verify != nil else { return legacyToken }

        // Phase 3 : suppression de l'ancienne clé
        _ = delete(service: finaryService, account: finaryLegacyKey)

        // Marquer la migration comme terminée
        UserDefaults.standard.set(true, forKey: finaryMigrationDoneDefaultsKey)
        return legacyToken
    }

    // MARK: - Finary Clerk Session Cookies (persist across iOS purges)

    private static let finaryCookiesPrefix = "clerkCookies_"

    /// Sérialise et persiste les cookies Clerk (*.finary.com) dans le Keychain.
    /// Appelé après chaque signIn / refreshJWT réussi.
    @discardableResult
    static func saveFinaryClerkCookies() -> Bool {
        let domains = ["clerk.finary.com", "finary.com"]
        let allCookies = HTTPCookieStorage.shared.cookies ?? []
        let relevant = allCookies.filter { cookie in
            domains.contains(where: { cookie.domain.contains($0) })
        }
        guard !relevant.isEmpty else { return false }
        let properties = relevant.compactMap { $0.properties }
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: properties, requiringSecureCoding: false) else { return false }
        return save(service: finaryService, account: finaryCookiesPrefix + currentProfileId, data: data)
    }

    /// Restaure les cookies Clerk depuis le Keychain vers HTTPCookieStorage.
    /// Appelé avant refreshJWT pour garantir que les cookies de session sont présents.
    static func restoreFinaryClerkCookies() {
        guard let data = load(service: finaryService, account: finaryCookiesPrefix + currentProfileId) else { return }
        guard let propertiesArray = try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSArray.self, NSDictionary.self, NSString.self, NSNumber.self, NSDate.self, NSURL.self], from: data) as? [[HTTPCookiePropertyKey: Any]] else { return }
        for props in propertiesArray {
            if let cookie = HTTPCookie(properties: props) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    /// Supprime les cookies Clerk persistés (appelé par clearAllSessionData).
    @discardableResult
    static func deleteFinaryClerkCookies() -> Bool {
        delete(service: finaryService, account: finaryCookiesPrefix + currentProfileId)
    }

    // MARK: - Enable Banking

    private static let ebService = "com.perso.BanquePerso.enablebanking"
    /// Ancienne clé unique (avant séparation par profil) — migrée une fois vers `app_id_<uuid>`.
    private static let ebLegacyAppIdAccount = "app_id"
    private static let ebLegacyPrivateKeyAccount = "private_key"

    private static let ebMigrationLock = NSLock()
    /// Flag en mémoire (évite de re-vérifier UserDefaults à chaque appel dans la même session).
    private static var didMigrateLegacyEBCredentials = false
    /// Flag persistant (évite de rejouer si l’app est tuée pendant la migration).
    private static let ebMigrationDoneDefaultsKey = "KeychainHelper.ebCredentialsMigrationDone"

    private static func ebAppIdAccount(for profileId: String) -> String { "app_id_\(profileId)" }
    private static func ebPrivateKeyAccount(for profileId: String) -> String { "private_key_\(profileId)" }

    /// Copie l’ancienne paire globale vers chaque profil, puis supprime les entrées legacy.
    /// Migration atomique : on vérifie les nouvelles entrées avant de supprimer les anciennes.
    private static func migrateLegacyEBCredentialsIfNeeded() {
        ebMigrationLock.lock()
        defer { ebMigrationLock.unlock() }

        // Court-circuit : déjà migré dans cette session ou lors d’un lancement précédent
        if didMigrateLegacyEBCredentials { return }
        if UserDefaults.standard.bool(forKey: ebMigrationDoneDefaultsKey) {
            didMigrateLegacyEBCredentials = true
            return
        }

        guard let legacyApp = load(service: ebService, account: ebLegacyAppIdAccount).flatMap({ String(data: $0, encoding: .utf8) }),
              let legacyKey = load(service: ebService, account: ebLegacyPrivateKeyAccount).flatMap({ String(data: $0, encoding: .utf8) }),
              !legacyApp.isEmpty, !legacyKey.isEmpty else {
            // Pas d’entrées legacy → migration complète (rien à faire)
            didMigrateLegacyEBCredentials = true
            UserDefaults.standard.set(true, forKey: ebMigrationDoneDefaultsKey)
            return
        }

        // Phase 1 : écriture dans les nouvelles clés per-profil
        var allWritten = true
        for profile in ProfileStore.shared.profiles {
            let pid = profile.id.uuidString
            if load(service: ebService, account: ebAppIdAccount(for: pid)) == nil {
                let wApp = save(service: ebService, account: ebAppIdAccount(for: pid), data: Data(legacyApp.utf8))
                let wKey = save(service: ebService, account: ebPrivateKeyAccount(for: pid), data: Data(legacyKey.utf8))
                if !wApp || !wKey { allWritten = false }
            }
        }

        // Phase 2 : vérification puis suppression des entrées legacy
        // On ne supprime que si toutes les écritures ont réussi et les données sont vérifiables.
        if allWritten {
            let allVerified = ProfileStore.shared.profiles.allSatisfy { profile in
                load(service: ebService, account: ebAppIdAccount(for: profile.id.uuidString)) != nil
            }
            if allVerified {
                _ = delete(service: ebService, account: ebLegacyAppIdAccount)
                _ = delete(service: ebService, account: ebLegacyPrivateKeyAccount)
                UserDefaults.standard.set(true, forKey: ebMigrationDoneDefaultsKey)
            }
        }

        didMigrateLegacyEBCredentials = true
    }

    static func saveEBAppId(_ appId: String) -> Bool {
        migrateLegacyEBCredentialsIfNeeded()
        return save(service: ebService, account: ebAppIdAccount(for: currentProfileId), data: Data(appId.utf8))
    }

    static func loadEBAppId() -> String? {
        migrateLegacyEBCredentialsIfNeeded()
        if let raw = load(service: ebService, account: ebAppIdAccount(for: currentProfileId)).flatMap({ String(data: $0, encoding: .utf8) }) {
            let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        if let raw = load(service: ebService, account: ebLegacyAppIdAccount).flatMap({ String(data: $0, encoding: .utf8) }) {
            let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        return nil
    }

    /// Variante scopée : Application ID d'un profil précis (sans fallback legacy).
    static func loadEBAppId(profileId: String) -> String? {
        guard let raw = load(service: ebService, account: ebAppIdAccount(for: profileId))
            .flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// Supprime l’Application ID Enable Banking pour le profil actif.
    static func deleteEBAppId() -> Bool { deleteEBAppId(profileId: currentProfileId) }

    static func deleteEBAppId(profileId: String) -> Bool {
        delete(service: ebService, account: ebAppIdAccount(for: profileId))
    }

    static func saveEBPrivateKey(_ pem: String) -> Bool {
        migrateLegacyEBCredentialsIfNeeded()
        return save(service: ebService, account: ebPrivateKeyAccount(for: currentProfileId), data: Data(pem.utf8))
    }

    static func loadEBPrivateKey() -> String? {
        migrateLegacyEBCredentialsIfNeeded()
        if let raw = load(service: ebService, account: ebPrivateKeyAccount(for: currentProfileId)).flatMap({ String(data: $0, encoding: .utf8) }) {
            let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        if let raw = load(service: ebService, account: ebLegacyPrivateKeyAccount).flatMap({ String(data: $0, encoding: .utf8) }) {
            let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : v
        }
        return nil
    }

    /// Variante scopée : clé privée PEM d'un profil précis (sans fallback legacy).
    static func loadEBPrivateKey(profileId: String) -> String? {
        guard let raw = load(service: ebService, account: ebPrivateKeyAccount(for: profileId))
            .flatMap({ String(data: $0, encoding: .utf8) }) else { return nil }
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    static func deleteEBPrivateKey() -> Bool { deleteEBPrivateKey(profileId: currentProfileId) }

    static func deleteEBPrivateKey(profileId: String) -> Bool {
        delete(service: ebService, account: ebPrivateKeyAccount(for: profileId))
    }

    /// Supprime les entrées globales legacy restantes (ex. après migration incomplète).
    static func deleteLegacyEBAppAndKey() -> Bool {
        let a = delete(service: ebService, account: ebLegacyAppIdAccount)
        let b = delete(service: ebService, account: ebLegacyPrivateKeyAccount)
        return a && b
    }

    private static var currentProfileId: String {
        ProfileStore.shared.activeProfile.id.uuidString
    }

    // MARK: - Session ID

    static func saveEBSessionId(_ sessionId: String) -> Bool {
        saveEBSessionId(sessionId, profileId: currentProfileId)
    }
    static func loadEBSessionId() -> String? {
        loadEBSessionId(profileId: currentProfileId)
    }
    static func deleteEBSessionId() -> Bool {
        deleteEBSessionId(profileId: currentProfileId)
    }

    static func saveEBSessionId(_ sessionId: String, profileId: String) -> Bool {
        save(service: ebService, account: "session_id_\(profileId)", data: Data(sessionId.utf8))
    }
    static func loadEBSessionId(profileId: String) -> String? {
        load(service: ebService, account: "session_id_\(profileId)").flatMap { String(data: $0, encoding: .utf8) }
    }
    static func deleteEBSessionId(profileId: String) -> Bool {
        delete(service: ebService, account: "session_id_\(profileId)")
    }

    // MARK: - Accounts JSON

    static func saveEBAccounts(_ json: Data) -> Bool {
        saveEBAccounts(json, profileId: currentProfileId)
    }
    static func loadEBAccounts() -> Data? {
        loadEBAccounts(profileId: currentProfileId)
    }
    static func deleteEBAccounts() -> Bool {
        deleteEBAccounts(profileId: currentProfileId)
    }

    static func saveEBAccounts(_ json: Data, profileId: String) -> Bool {
        save(service: ebService, account: "accounts_json_\(profileId)", data: json)
    }
    static func loadEBAccounts(profileId: String) -> Data? {
        load(service: ebService, account: "accounts_json_\(profileId)")
    }
    static func deleteEBAccounts(profileId: String) -> Bool {
        delete(service: ebService, account: "accounts_json_\(profileId)")
    }
}

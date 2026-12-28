import Foundation
import Security

enum EnableBankingError: Error, LocalizedError {
    case notConfigured
    case notAuthenticated
    case invalidResponse
    case network(Error)
    case apiError(String)
    /// Serveur Enable Banking en erreur (HTTP 5xx).
    case serverError(statusCode: Int)
    /// Quota API dépassé (HTTP 429) — relancer après un délai.
    case rateLimited
    /// Accès refusé par l'API (HTTP 401/403) — session expirée ou token révoqué.
    case unauthorized
    /// Ressource introuvable (HTTP 404) — compte UID inconnu ou supprimé.
    case notFound

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Enable Banking non configuré (app_id / clé privée manquante)."
        case .notAuthenticated:
            return "Session Enable Banking expirée. Reconnectez-vous dans les réglages."
        case .invalidResponse:
            return "Réponse invalide de Enable Banking."
        case .network(let e):
            return "Erreur réseau : \(e.localizedDescription)"
        case .apiError(let msg):
            return msg
        case .serverError(let code):
            return "Erreur serveur Enable Banking (\(code)). Réessayez dans quelques minutes."
        case .rateLimited:
            return "Limite d'appels API atteinte. Patientez quelques minutes avant de relancer."
        case .unauthorized:
            return "Accès refusé par Enable Banking (session expirée ou token révoqué). Reconnectez-vous."
        case .notFound:
            return "Compte introuvable sur Enable Banking. Vérifiez la sélection de comptes dans les réglages."
        }
    }

    /// Construit l'erreur adaptée à partir d'un code HTTP.
    static func from(httpStatusCode code: Int, body: String = "") -> EnableBankingError {
        switch code {
        case 401, 403: return .unauthorized
        case 404:      return .notFound
        case 429:      return .rateLimited
        case 500...:   return .serverError(statusCode: code)
        default:       return .apiError("Erreur HTTP \(code)\(body.isEmpty ? "" : ": \(body)")")
        }
    }
}

struct EBAccount: Codable, Identifiable {
    let uid: String
    let iban: String?
    let name: String?
    let currency: String?
    let cashAccountType: String?

    var id: String { uid }

    enum CodingKeys: String, CodingKey {
        case uid
        case iban
        case name
        case currency
        case cashAccountType = "cash_account_type"
    }
}

struct EBBalance: Codable {
    let amount: String
    let currency: String
    let balanceType: String?
    /// Date à laquelle le solde est valable (« YYYY-MM-DD »), si l'ASPSP la fournit.
    var referenceDate: String? = nil

    enum CodingKeys: String, CodingKey {
        case amount, currency
        case balanceType = "balance_type"
        case referenceDate = "reference_date"
    }
}

struct EBTransaction: Identifiable {
    let transactionId: String?
    let entryReference: String?
    let amount: String
    let currency: String
    let creditDebitIndicator: String?
    let status: String?
    let bookingDate: String?
    let valueDate: String?
    let transactionDate: String?
    let remittanceInformation: [String]?
    let creditorName: String?
    let debtorName: String?
    /// IBAN du bénéficiaire (creditor) pour les débits — permet d'afficher les « bénéficiaires récents » dans les virements.
    let creditorAccountIban: String?
    /// Référence structurée (ex. RF…) si l’ASPSP la fournit.
    let referenceNumber: String?
    /// Champ `note` de l’API (distinct de `remittance_information` / `label` dans notre import).
    let apiNote: String?
    /// Clés JSON présentes après fusion (diagnostic si dates/refs nulles).
    let responseKeysSample: String?
    private let _generatedId = UUID().uuidString

    var id: String { transactionId ?? entryReference ?? _generatedId }

    /// Identifiant stable pour dédupliquer : entry_reference est immutable (doc API), on le privilégie.
    /// Sinon transaction_id, sinon clé déterministe (montant + date + libellé) pour éviter les doublons.
    func stableExternalId(accountUid: String) -> String {
        if let ref = entryReference, !ref.isEmpty { return "eb_\(accountUid)_\(ref)" }
        if let tid = transactionId, !tid.isEmpty { return "eb_\(accountUid)_\(tid)" }
        let dateStr = valueDate ?? bookingDate ?? transactionDate ?? ""
        let safeLabel = label.replacingOccurrences(of: " ", with: "_").filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let key = "\(amount)_\(dateStr)_\(safeLabel.prefix(80))"
        return "eb_\(accountUid)_\(key)"
    }

    var parsedAmount: Double { Double(amount) ?? 0 }
    var isCredit: Bool { creditDebitIndicator == "CRDT" }

    /// Libellé complet : toutes les lignes de remittance_information. Ordre inversé (merchant en premier) sauf pour les virements Livret A SUP où on garde l'ordre API (ex. "VIR LIVRET A SUP · C26W26065M034736") pour que la liste n'affiche que « VIR LIVRET A SUP ». Pour les transactions standard, le suffixe « CARTE XXXX » est retiré du nom du marchand.
    var label: String {
        let parts: [String] = remittanceInformation?.compactMap { s in
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        } ?? []
        if !parts.isEmpty {
            let isVirLivretASup = parts.contains { $0.uppercased().contains("VIR LIVRET A SUP") }
            if isVirLivretASup {
                return parts.joined(separator: " · ")
            }
            let virDePart = parts.first { $0.range(of: "VIR de", options: .caseInsensitive) != nil }
            let codePart = parts.first { $0.count <= 20 && $0.range(of: "VIR de", options: .caseInsensitive) == nil }
            if let vir = virDePart, let code = codePart, vir != code {
                return "\(vir) · \(code)"
            }
            let reversed = parts.reversed()
            guard let first = reversed.first else { return parts.reversed().joined(separator: " · ") }
            let merchantOnly = Self.merchantNameWithoutCardSuffix(first)
            let rest = reversed.dropFirst()
            if rest.isEmpty {
                return merchantOnly
            }
            return ([merchantOnly] + rest).joined(separator: " · ")
        }
        if isCredit, let name = debtorName, !name.isEmpty { return name }
        if !isCredit, let name = creditorName, !name.isEmpty { return name }
        return "Transaction"
    }

    private static func merchantNameWithoutCardSuffix(_ s: String) -> String {
        LabelNormalizer.stripCardSuffix(from: s)
    }

    static func merchantPart(from label: String) -> String {
        let parts = label.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let virPart = parts.first(where: { $0.range(of: "VIR", options: .caseInsensitive) != nil }) {
            return virPart
        }
        return parts.first ?? label
    }

    /// Indique si la transaction est à venir côté banque (PDNG ou OTHR selon l’ASPSP).
    var isUpcomingFromAPI: Bool {
        let s = (status ?? "").uppercased()
        return s == "PDNG" || s == "OTHR"
    }

    private static let dateOnlyFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt
    }()

    private static let isoBasicFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return fmt
    }()

    private static let isoMillisFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .current
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"
        return fmt
    }()

    private static let isoWithTzFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return fmt
    }()

    /// Date utilisée pour l'affichage et le filtre passé/à venir.
    /// - **BOOK** (et statuts comptabilisés) : `booking_date` → `value_date` → `transaction_date` (ordre ISO habituel).
    /// - **PDNG / OTHR** : `value_date` en premier — beaucoup d’ASPSP (ex. CIC) y mettent la **date d’exécution prévue**,
    ///   alors que `booking_date` peut correspondre à la date d’ordre ou d’annonce plus tôt (écart type : 25/03 vs 08/04).
    var parsedDate: Date {
        let todayStart = Calendar.current.startOfDay(for: Date())
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: todayStart) ?? todayStart.addingTimeInterval(86400)

        func parseDate(_ s: String?) -> Date? {
            guard let s = s else { return nil }
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            if trimmed.count == 10 && trimmed.filter({ $0 == "-" }).count == 2 {
                return Self.dateOnlyFormatter.date(from: trimmed)
            }
            if trimmed.count >= 19, let d = Self.isoBasicFormatter.date(from: String(trimmed.prefix(19))) {
                return Calendar.current.startOfDay(for: d)
            }
            if trimmed.count >= 23, let d = Self.isoMillisFormatter.date(from: String(trimmed.prefix(23))) {
                return Calendar.current.startOfDay(for: d)
            }
            if let d = Self.isoWithTzFormatter.date(from: trimmed) {
                return Calendar.current.startOfDay(for: d)
            }
            return nil
        }

        func bumpIfUpcomingSameCalendarDay(_ date: Date) -> Date {
            if isUpcomingFromAPI && date >= todayStart && date < tomorrow { return tomorrow }
            return date
        }

        let rawDatesInOrder: [String?] = isUpcomingFromAPI
            ? [valueDate, bookingDate, transactionDate]
            : [bookingDate, valueDate, transactionDate]

        for raw in rawDatesInOrder {
            if let date = parseDate(raw) {
                return bumpIfUpcomingSameCalendarDay(date)
            }
        }
        if isUpcomingFromAPI { return tomorrow }
        return Date()
    }
}

enum EnableBankingService {
    private static let iso8601Formatter = ISO8601DateFormatter()
    private static let apiRoot = "https://api.enablebanking.com"
    /// La préprod est une app distincte installée à côté : chacune a son schéma pour que la banque revienne dans la bonne.
    static let isPreprod = Bundle.main.bundleIdentifier?.hasSuffix(".preprod") == true
    static let callbackScheme = isPreprod ? "banqueperso-preprod" : "banqueperso"
    private static let webRedirectURL = "https://banque-perso.vercel.app/"
    static let callbackURL = "\(callbackScheme)://enablebanking-callback"

    static var isConfigured: Bool {
        KeychainHelper.loadEBAppId() != nil && KeychainHelper.loadEBPrivateKey() != nil
    }

    static var hasSession: Bool {
        KeychainHelper.loadEBSessionId() != nil
    }

    // MARK: - Validité de session (consentement PSD2 : 90 jours max, PAS de refresh token)
    //
    // Une session Enable Banking ne peut pas être prolongée silencieusement : c'est une
    // contrainte réglementaire (consentement SCA). « Rafraîchir » = relancer toute
    // l'autorisation (startAuthorization → login banque + auth forte → createSession).
    // On stocke donc la date d'expiration pour prévenir l'utilisateur à l'avance.

    private static func sessionValidUntilKey(profileId: String) -> String {
        "ebSessionValidUntil_\(profileId)"
    }

    /// Date d'expiration de la session EB du profil courant (nil si inconnue/absente).
    static var sessionValidUntil: Date? {
        sessionValidUntil(profileId: ProfileStore.shared.activeProfile.id.uuidString)
    }

    static func sessionValidUntil(profileId: String) -> Date? {
        let ts = UserDefaults.standard.double(forKey: sessionValidUntilKey(profileId: profileId))
        return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    static func daysUntilSessionExpiry(profileId: String) -> Int? {
        guard KeychainHelper.loadEBSessionId(profileId: profileId) != nil,
              let validUntil = sessionValidUntil(profileId: profileId) else { return nil }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: validUntil).day ?? 0
        return max(0, days)
    }

    /// True si la session expire dans ≤ 7 jours (ou est déjà expirée).
    static var sessionExpiresSoon: Bool {
        guard let days = daysUntilSessionExpiry else { return false }
        return days <= 7
    }

    static func saveSessionValidUntil(_ date: Date, profileId: String) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: sessionValidUntilKey(profileId: profileId))
    }

    static func clearSessionValidUntil(profileId: String) {
        UserDefaults.standard.removeObject(forKey: sessionValidUntilKey(profileId: profileId))
    }

    /// Extrait `access.valid_until` de la réponse /sessions. nil si absent/illisible.
    private static func parseSessionValidUntil(from json: [String: Any]) -> Date? {
        guard let access = json["access"] as? [String: Any],
              let str = access["valid_until"] as? String else { return nil }
        return iso8601Formatter.date(from: str)
    }

    // MARK: - Sonde live de session (statut réel côté Enable Banking)

    /// Résultat d'un appel réel à l'API pour connaître le vrai état d'une session.
    enum SessionProbe: Equatable {
        case valid(validUntil: Date?)   // session active (status AUTHORIZED)
        case expired(status: String)    // session connue mais inutilisable (EXPIRED/REVOKED/CLOSED/INVALID…)
        case noSession                  // aucun session_id stocké pour ce profil
        case notConfigured              // app_id / clé privée manquants
        case networkError(String)       // pas de réseau / timeout / erreur transport
        case authError                  // 401/403 sur l'app elle-même (clé privée / app_id invalides)

        var isUsable: Bool { if case .valid = self { return true } else { return false } }
    }

    /// Interroge `GET /sessions/{id}` avec les credentials du profil donné.
    /// Donne la vérité terrain : la présence d'un session_id en Keychain ne suffit pas.
    static func checkSessionStatus(profileId: String) async -> SessionProbe {
        guard let sessionId = KeychainHelper.loadEBSessionId(profileId: profileId) else {
            return .noSession
        }
        if SimulatedBank.isSimulatedSession(sessionId) {
            return .valid(validUntil: sessionValidUntil(profileId: profileId))
        }
        guard let jwt = generateJWT(profileId: profileId) else {
            return .notConfigured
        }
        guard let url = URL(string: "\(apiRoot)/sessions/\(sessionId)") else {
            return .networkError("URL invalide")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("BanquePerso/1.0 (iOS; EnableBanking)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

            // 404 : session inconnue côté EB → expirée/révoquée/purgée.
            if statusCode == 404 {
                return .expired(status: "INTROUVABLE")
            }
            // 401/403 sans corps de session : problème d'authentification de l'app.
            if statusCode == 401 || statusCode == 403 {
                return .authError
            }
            guard statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .networkError("HTTP \(statusCode)")
            }

            let status = (json["status"] as? String)?.uppercased() ?? ""
            let validUntil = parseSessionValidUntil(from: json)

            switch status {
            case "AUTHORIZED", "VALID", "":
                // "" : certaines banques n'exposent pas de status → 200 = utilisable.
                if let validUntil { saveSessionValidUntil(validUntil, profileId: profileId) }
                return .valid(validUntil: validUntil)
            default:
                return .expired(status: status)
            }
        } catch {
            return .networkError(error.localizedDescription)
        }
    }

    // MARK: - JWT RS256

    private static func generateJWT() -> String? {
        guard let appId = KeychainHelper.loadEBAppId(),
              let pemString = KeychainHelper.loadEBPrivateKey() else { return nil }
        return generateJWT(appId: appId, pemString: pemString)
    }

    /// JWT scopé : permet de sonder un profil non-actif (credentials par profil).
    private static func generateJWT(profileId: String) -> String? {
        guard let appId = KeychainHelper.loadEBAppId(profileId: profileId),
              let pemString = KeychainHelper.loadEBPrivateKey(profileId: profileId) else { return nil }
        return generateJWT(appId: appId, pemString: pemString)
    }

    private static func generateJWT(appId: String, pemString: String) -> String? {
        guard let privateKey = loadRSAPrivateKey(pem: pemString) else {
            return nil
        }

        let now = Int(Date().timeIntervalSince1970)
        let exp = now + 3600

        let headerDict: [String: String] = ["typ": "JWT", "alg": "RS256", "kid": appId]
        let payloadDict: [String: Any] = [
            "iss": "enablebanking.com",
            "aud": "api.enablebanking.com",
            "iat": now,
            "exp": exp
        ]
        guard let headerData = try? JSONSerialization.data(withJSONObject: headerDict, options: [.sortedKeys]),
              let payloadData = try? JSONSerialization.data(withJSONObject: payloadDict, options: [.sortedKeys]) else {
            return nil
        }

        let headerB64 = base64URLEncode(headerData)
        let payloadB64 = base64URLEncode(payloadData)
        let signingInput = "\(headerB64).\(payloadB64)"

        guard let signatureData = rsaSHA256Sign(data: Data(signingInput.utf8), privateKey: privateKey) else {
            return nil
        }
        let signatureB64 = base64URLEncode(signatureData)
        return "\(signingInput).\(signatureB64)"
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func loadRSAPrivateKey(pem: String) -> SecKey? {
        let stripped = pem
            .replacingOccurrences(of: "-----BEGIN RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END RSA PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----BEGIN ENCRYPTED PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END ENCRYPTED PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard var keyData = Data(base64Encoded: stripped) else {
            return nil
        }

        if let pkcs1 = extractPKCS1FromPKCS8(keyData) {
            keyData = pkcs1
        }

        func createKey(type: CFString) -> SecKey? {
            let attributes: [String: Any] = [
                kSecAttrKeyType as String: type,
                kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
            ]

            var error: Unmanaged<CFError>?
            let key = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error)
            if key == nil {
            }
            return key
        }

        if let rsaKey = createKey(type: kSecAttrKeyTypeRSA) {
            return rsaKey
        }

        return nil
    }

    /// Extrait la clé privée RSA au format PKCS#1 depuis un blob PKCS#8 (DER).
    private static func extractPKCS1FromPKCS8(_ pkcs8: Data) -> Data? {
        let bytes = [UInt8](pkcs8)
        guard bytes.count >= 3 else { return nil }
        guard bytes[0] == 0x30 else { return nil }

        var offset = 1
        let (seqLen, seqLenBytes) = readDERLength(bytes: bytes, at: offset)
        offset += seqLenBytes
        guard offset + seqLen <= bytes.count else { return nil }
        let end = offset + seqLen

        guard offset + 3 <= end, bytes[offset] == 0x02, bytes[offset + 1] == 0x01, bytes[offset + 2] == 0x00 else {
            return nil
        }
        offset += 3

        guard offset < end, bytes[offset] == 0x30 else { return nil }
        offset += 1
        let (algLen, algLenBytes) = readDERLength(bytes: bytes, at: offset)
        offset += algLenBytes + algLen

        guard offset < end, bytes[offset] == 0x04 else { return nil }
        offset += 1
        let (octetLen, octetLenBytes) = readDERLength(bytes: bytes, at: offset)
        offset += octetLenBytes
        guard offset + octetLen <= end else { return nil }
        return Data(bytes[offset ..< (offset + octetLen)])
    }

    private static func readDERLength(bytes: [UInt8], at: Int) -> (length: Int, numBytesConsumed: Int) {
        guard at < bytes.count else { return (0, 0) }
        if bytes[at] < 0x80 {
            return (Int(bytes[at]), 1)
        }
        let numLenBytes = Int(bytes[at] & 0x7f)
        guard at + 1 + numLenBytes <= bytes.count else { return (0, 0) }
        var length = 0
        for i in 0 ..< numLenBytes {
            length = (length << 8) | Int(bytes[at + 1 + i])
        }
        return (length, 1 + numLenBytes)
    }

    private static func rsaSHA256Sign(data: Data, privateKey: SecKey) -> Data? {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            data as CFData,
            &error
        ) else { return nil }
        return signature as Data
    }

    /// Point de passage de tous les appels API : la préprod peut y répondre à la place de la banque.
    private static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if let simulated = try await SimulatedBank.response(to: request) { return simulated }
        return try await URLSession.shared.data(for: request)
    }

    private static func authorizedRequest(url: URL, method: String = "GET", body: Data? = nil, profileId: String? = nil) -> URLRequest? {
        if SimulatedBank.handles(url) { return URLRequest(url: url) }
        // profileId fourni : signe avec les credentials de CE profil (sync multi-profil en BGTask,
        // où le profil synchronisé n'est pas forcément le profil actif). Sans profileId : profil
        // actif (flows UI historiques). Pas de repli croisé : si les clés du profil demandé
        // manquent, on échoue (.notConfigured) plutôt que d'appeler l'API avec celles d'un autre.
        let jwt: String?
        if let profileId {
            jwt = generateJWT(profileId: profileId)
        } else {
            jwt = generateJWT()
        }
        guard let jwt else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("BanquePerso/1.0 (iOS; EnableBanking)", forHTTPHeaderField: "User-Agent")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    /// Corps d’erreur JSON Enable Banking (`message`, `error`, `detail`).
    private static func parseEnableBankingErrorBody(_ data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let message = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let errorCode = (json["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if let m = message, !m.isEmpty { parts.append(m) }
        if let e = errorCode, !e.isEmpty { parts.append("[\(e)]") }
        if let detail = json["detail"] {
            if let s = detail as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(s)
            } else if JSONSerialization.isValidJSONObject(detail),
                      let ddata = try? JSONSerialization.data(withJSONObject: detail, options: []),
                      let ds = String(data: ddata, encoding: .utf8), !ds.isEmpty {
                parts.append(ds)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - ASPSP (liste de banques)

    struct ASPSP: Codable, Identifiable, Hashable {
        let name: String
        let country: String
        var id: String { "\(country)_\(name)" }
    }

    static func fetchAvailableBanks(country: String = "FR", profileId: String) async -> Result<[ASPSP], EnableBankingError> {
        guard let url = URL(string: "\(apiRoot)/aspsps?country=\(country)"),
              let req = authorizedRequest(url: url, profileId: profileId) else {
            return .failure(.notConfigured)
        }
        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200 else {
                let parsed = parseEnableBankingErrorBody(data)
                let rawSnippet = String(data: data, encoding: .utf8).map { String($0.prefix(400)) }
                if let parsed {
                    return .failure(.apiError(parsed))
                }
                if let raw = rawSnippet, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return .failure(.apiError("HTTP \(statusCode) — \(raw)"))
                }
                return .failure(.apiError("Erreur \(statusCode) lors de la récupération des banques."))
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let aspsps = json["aspsps"] as? [[String: Any]] {
                let banks = aspsps.compactMap { raw -> ASPSP? in
                    guard let name = raw["name"] as? String,
                          let country = raw["country"] as? String else { return nil }
                    return ASPSP(name: name, country: country)
                }
                return .success(banks.sorted { $0.name < $1.name })
            }
            if let arr = try? JSONDecoder().decode([ASPSP].self, from: data) {
                return .success(arr.sorted { $0.name < $1.name })
            }
            return .failure(.invalidResponse)
        } catch {
            return .failure(.network(error))
        }
    }

    // MARK: - Auth flow

    // Entre la demande et le retour de la banque, l'utilisateur peut changer de profil, ou l'app être relancée :
    // chaque profil garde l'identifiant de sa demande (`state`), que la banque renvoie.
    private static func pendingStateKey(profileId: String) -> String { "eb_pending_auth_state_\(profileId)" }

    static func rememberAuthorization(state: String, profileId: String) {
        UserDefaults.standard.set(state, forKey: pendingStateKey(profileId: profileId))
    }

    static func forgetAuthorization(profileId: String) {
        UserDefaults.standard.removeObject(forKey: pendingStateKey(profileId: profileId))
    }

    /// Profil qui a lancé cette demande (nil : inconnue).
    static func authorizingProfileId(state: String?, among profileIds: [UUID]) -> UUID? {
        guard let state, !state.isEmpty else { return nil }
        return profileIds.first { UserDefaults.standard.string(forKey: pendingStateKey(profileId: $0.uuidString)) == state }
    }

    static func startAuthorization(bankName: String = "CIC", bankCountry: String = "FR", profileId: String) async -> Result<URL, EnableBankingError> {
        guard let url = URL(string: "\(apiRoot)/auth") else { return .failure(.invalidResponse) }

        // La page de retour lit ce préfixe pour choisir l'app à rouvrir.
        let state = (isPreprod ? "preprod-" : "") + UUID().uuidString
        let body: [String: Any] = [
            "access": [
                "valid_until": iso8601Formatter.string(from: Date().addingTimeInterval(90 * 86400)),
                "balances": true,
                "transactions": true
            ],
            "aspsp": ["name": bankName, "country": bankCountry],
            "state": state,
            "redirect_url": webRedirectURL,
            "language": "fr"
        ]

        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else {
            return .failure(.invalidResponse)
        }

        guard let req = authorizedRequest(url: url, method: "POST", body: jsonData, profileId: profileId) else {
            return .failure(.notConfigured)
        }

        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let urlStr = json["url"] as? String,
                  let redirectURL = URL(string: urlStr) else {
                let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
                return .failure(.apiError(msg ?? "Erreur \(statusCode)"))
            }
            rememberAuthorization(state: state, profileId: profileId)
            return .success(redirectURL)
        } catch {
            return .failure(.network(error))
        }
    }

    static func createSession(code: String, profileId: String) async -> Result<[EBAccount], EnableBankingError> {
        guard let url = URL(string: "\(apiRoot)/sessions") else { return .failure(.invalidResponse) }
        let body = try? JSONSerialization.data(withJSONObject: ["code": code])
        guard let req = authorizedRequest(url: url, method: "POST", body: body, profileId: profileId) else {
            return .failure(.notConfigured)
        }

        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let sessionId = json["session_id"] as? String else {
                let rawBody = String(data: data, encoding: .utf8) ?? "(vide)"
                AppLogger.data.error("Enable Banking POST /sessions échec \((response as? HTTPURLResponse)?.statusCode ?? 0): \(rawBody.prefix(500))")
                return .failure(.apiError("Impossible de créer la session (\((response as? HTTPURLResponse)?.statusCode ?? 0))"))
            }
            _ = KeychainHelper.saveEBSessionId(sessionId, profileId: profileId)

            // Mémorise l'expiration du consentement (J+90 par défaut, ou la date
            // réelle renvoyée par l'API si présente) pour prévenir avant échéance.
            let validUntil = parseSessionValidUntil(from: json) ?? Date().addingTimeInterval(90 * 86400)
            saveSessionValidUntil(validUntil, profileId: profileId)

            var accounts = parseAccounts(from: json)

            // Certaines banques (Boursorama, etc.) renvoient `accounts` comme [String] (UUIDs)
            // au lieu d'objets complets. Dans ce cas, on récupère les détails via GET /accounts/{uid}/details.
            if accounts.isEmpty {
                let uids = extractAccountUids(from: json)
                if !uids.isEmpty {
                    AppLogger.data.info("Enable Banking: \(uids.count) UIDs trouvés, récupération des détails…")
                    accounts = await fetchAccountDetails(uids: uids, profileId: profileId)
                }
            }

            AppLogger.data.info("Enable Banking: \(accounts.count) compte(s) récupéré(s)")

            if let encoded = try? JSONEncoder().encode(accounts) {
                _ = KeychainHelper.saveEBAccounts(encoded, profileId: profileId)
            }

            return .success(accounts)
        } catch {
            return .failure(.network(error))
        }
    }

    /// Extrait les UIDs de comptes depuis la réponse, que `accounts` soit un tableau d'objets ou de strings.
    private static func extractAccountUids(from json: [String: Any]) -> [String] {
        // Cas 1 : accounts = [String] (liste d'UUIDs)
        if let stringArray = json["accounts"] as? [String], !stringArray.isEmpty {
            return stringArray
        }
        // Cas 2 : accounts_data = [{uid: "...", ...}]
        if let dataArray = json["accounts_data"] as? [[String: Any]] {
            return dataArray.compactMap { $0["uid"] as? String }
        }
        // Cas 3 : accounts = [{uid: "..."}] (déjà géré par parseAccounts, mais au cas où)
        if let objArray = json["accounts"] as? [[String: Any]] {
            return objArray.compactMap { ($0["uid"] as? String) ?? ($0["accountId"] as? String) }
        }
        return []
    }

    /// Récupère les détails de chaque compte via GET /accounts/{uid}/details.
    private static func fetchAccountDetails(uids: [String], profileId: String) async -> [EBAccount] {
        await withTaskGroup(of: EBAccount?.self, returning: [EBAccount].self) { group in
            for uid in uids {
                group.addTask {
                    guard let url = URL(string: "\(apiRoot)/accounts/\(uid)/details"),
                          let req = authorizedRequest(url: url, profileId: profileId) else { return nil }
                    do {
                        let (data, response) = try await send(req)
                        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                        guard statusCode == 200,
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            AppLogger.data.error("Enable Banking GET /accounts/\(uid)/details échec \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                            return EBAccount(uid: uid, iban: nil, name: nil, currency: "EUR", cashAccountType: nil)
                        }

                        let accountId = json["account_id"] as? [String: Any]
                        let identifications = json["identifications"] as? [[String: Any]]
                        let allAccountIds = json["all_account_ids"] as? [[String: Any]]

                        var iban = (accountId?["iban"] as? String) ?? (accountId?["identification"] as? String)
                        if iban == nil, let idList = identifications {
                            iban = idList.first { ($0["schemeName"] as? String ?? $0["scheme_name"] as? String)?.uppercased() == "IBAN" }?["identification"] as? String
                        }
                        if iban == nil, let idList = allAccountIds {
                            iban = idList.first { ($0["schemeName"] as? String ?? $0["scheme_name"] as? String)?.uppercased() == "IBAN" }?["identification"] as? String
                        }

                        let name = (json["name"] as? String) ?? (json["product"] as? String) ?? (json["details"] as? String)
                        let currency = json["currency"] as? String
                        let cashAccountType = (json["cash_account_type"] as? String) ?? (json["cashAccountType"] as? String)
                        return EBAccount(uid: uid, iban: iban, name: name, currency: currency, cashAccountType: cashAccountType)
                    } catch {
                        AppLogger.data.error("Enable Banking GET /accounts/\(uid)/details erreur: \(error.localizedDescription)")
                        return EBAccount(uid: uid, iban: nil, name: nil, currency: "EUR", cashAccountType: nil)
                    }
                }
            }
            var results: [EBAccount] = []
            for await account in group {
                if let account { results.append(account) }
            }
            return results
        }
    }

    private static func parseAccounts(from json: [String: Any]) -> [EBAccount] {
        // On ne parse que si `accounts` est un tableau d'objets (pas de strings)
        guard let accountsArray = json["accounts"] as? [[String: Any]], !accountsArray.isEmpty else {
            // Essayer accounts_data (format GET /sessions)
            guard let dataArray = json["accounts_data"] as? [[String: Any]], !dataArray.isEmpty else {
                return []
            }
            // accounts_data a souvent uniquement uid + identification_hash
            return dataArray.compactMap { raw -> EBAccount? in
                guard let uid = raw["uid"] as? String, !uid.isEmpty else { return nil }
                let name = raw["name"] as? String
                let currency = raw["currency"] as? String
                return EBAccount(uid: uid, iban: nil, name: name, currency: currency, cashAccountType: nil)
            }
        }

        var seenKeys: Set<String> = []
        return accountsArray.compactMap { raw -> EBAccount? in
            let uid = (raw["uid"] as? String) ?? (raw["accountId"] as? String)
            guard let uid = uid, !uid.isEmpty else { return nil }
            let accountId = (raw["account_id"] as? [String: Any]) ?? (raw["accountId"] as? [String: Any])
            let identifications = raw["identifications"] as? [[String: Any]]
            let allAccountIds = raw["all_account_ids"] as? [[String: Any]]
            var iban = (accountId?["iban"] as? String) ?? (accountId?["identification"] as? String)
            if iban == nil, let idList = identifications {
                iban = idList.first { ($0["schemeName"] as? String ?? $0["scheme_name"] as? String)?.uppercased() == "IBAN" }?["identification"] as? String
            }
            if iban == nil, let idList = allAccountIds {
                iban = idList.first { ($0["schemeName"] as? String ?? $0["scheme_name"] as? String)?.uppercased() == "IBAN" }?["identification"] as? String
            }
            let key = (iban ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? uid : (iban ?? uid)
            if seenKeys.contains(key) { return nil }
            seenKeys.insert(key)
            let name = (raw["name"] as? String) ?? (raw["product"] as? String) ?? (raw["details"] as? String)
            let currency = raw["currency"] as? String
            let cashAccountType = (raw["cash_account_type"] as? String) ?? (raw["cashAccountType"] as? String)
            return EBAccount(uid: uid, iban: iban, name: name, currency: currency, cashAccountType: cashAccountType)
        }
    }

    static func loadCachedAccounts(profileId: String? = nil) -> [EBAccount] {
        let effectivePid = profileId ?? ProfileStore.shared.activeProfile.id.uuidString
        guard let data = KeychainHelper.loadEBAccounts(profileId: effectivePid),
              let decoded = try? JSONDecoder().decode([EBAccount].self, from: data) else { return [] }

        // Filtrer les UIDs exclus pour ce profil (comptes appartenant à un autre profil)
        let excluded = loadExcludedEBUids(profileId: effectivePid)

        var seen: Set<String> = []
        return decoded.filter { acc in
            guard !excluded.contains(acc.uid) else { return false }
            let key = (acc.iban ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? acc.uid : (acc.iban ?? acc.uid)
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }

    // MARK: - Per-profile EB account exclusion

    /// Charge les UIDs de comptes EB exclus de ce profil (stockés dans UserDefaults).
    static func loadExcludedEBUids(profileId: String) -> Set<String> {
        let key = "eb_excluded_uids_\(profileId)"
        guard let data = UserDefaults.standard.data(forKey: key),
              let uids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(uids)
    }

    /// Sauvegarde la liste des UIDs exclus pour ce profil.
    static func saveExcludedEBUids(_ uids: Set<String>, profileId: String) {
        let key = "eb_excluded_uids_\(profileId)"
        if let data = try? JSONEncoder().encode(Array(uids)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Exclut un compte EB de la synchronisation de ce profil.
    static func excludeEBAccount(uid: String, profileId: String) {
        var set = loadExcludedEBUids(profileId: profileId)
        set.insert(uid)
        saveExcludedEBUids(set, profileId: profileId)
    }

    /// Ré-inclut un compte EB dans la synchronisation de ce profil.
    static func includeEBAccount(uid: String, profileId: String) {
        var set = loadExcludedEBUids(profileId: profileId)
        set.remove(uid)
        saveExcludedEBUids(set, profileId: profileId)
    }

    // MARK: - Balances

    static func fetchBalances(accountUid: String, profileId: String? = nil) async -> Result<[EBBalance], EnableBankingError> {
        guard let url = URL(string: "\(apiRoot)/accounts/\(accountUid)/balances"),
              let req = authorizedRequest(url: url, profileId: profileId) else {
            return .failure(hasSession ? .notConfigured : .notAuthenticated)
        }
        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 || statusCode == 403 {
                return .failure(.notAuthenticated)
            }
            guard statusCode == 200 else { return .failure(.invalidResponse) }
            let balancesRaw: [[String: Any]]
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let arr = json["balances"] as? [[String: Any]] { balancesRaw = arr }
                else if let arr = (json["data"] as? [String: Any])?["balances"] as? [[String: Any]] { balancesRaw = arr }
                else { return .failure(.invalidResponse) }
            } else if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                balancesRaw = arr
            } else {
                return .failure(.invalidResponse)
            }
            let balances: [EBBalance] = balancesRaw.compactMap { raw in
                let amountObj = (raw["balance_amount"] as? [String: Any]) ?? (raw["balanceAmount"] as? [String: Any])
                guard let amountObj = amountObj else { return nil }
                let amount: String = (amountObj["amount"] as? String)
                    ?? (amountObj["amount"] as? NSNumber).map { String(format: "%.2f", $0.doubleValue) }
                    ?? "0"
                let currency = (amountObj["currency"] as? String) ?? "EUR"
                let balanceType = (raw["balance_type"] as? String) ?? (raw["balanceType"] as? String)
                let referenceDate = (raw["reference_date"] as? String) ?? (raw["referenceDate"] as? String)
                return EBBalance(amount: amount, currency: currency, balanceType: balanceType, referenceDate: referenceDate)
            }
            return .success(balances)
        } catch {
            return .failure(.network(error))
        }
    }

    static func preferredBalanceAmount(from balances: [EBBalance]) -> String? {
        preferredBalance(from: balances)?.amount
    }

    static func preferredBalance(from balances: [EBBalance]) -> EBBalance? {
        let clbd = balances.first { ($0.balanceType ?? "").uppercased() == "CLBD" }
        let xpcd = balances.first { ($0.balanceType ?? "").uppercased() == "XPCD" }
        return clbd ?? xpcd ?? balances.first
    }

    /// Moment où le solde est valable : fin de sa date de référence (solde de clôture d'un jour passé),
    /// sinon maintenant.
    static func balanceValidityDate(_ balance: EBBalance, now: Date = Date()) -> Date {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        guard let raw = balance.referenceDate,
              let day = fmt.date(from: String(raw.prefix(10))) else { return now }
        let cal = Calendar.current
        let endOfDay = cal.date(byAdding: DateComponents(day: 1, second: -1), to: cal.startOfDay(for: day)) ?? now
        return min(endOfDay, now)
    }

    private static let balanceLock = NSLock()
    /// Cache du solde API par profil — un cache global mélangeait les soldes au changement de profil.
    private static var cachedApiBalanceByProfileId: [UUID: (value: Double, date: Date)] = [:]
    private static let balanceCacheTTL: TimeInterval = 300

    /// - Parameter forceRefresh: si `true`, ignore le cache mémoire (TTL 5 min). À utiliser avec
    ///   `DashboardViewModel.refreshApiBalance(force: true)` (pull-to-refresh) pour éviter un solde périmé.
    static func fetchTotalBalanceFromAPI(profileId: UUID? = nil, forceRefresh: Bool = false) async -> Double {
        let profileId = profileId ?? ProfileStore.shared.activeProfile.id
        let ebAccounts = loadCachedAccounts(profileId: profileId.uuidString)
        guard !ebAccounts.isEmpty else { return 0 }
        if !forceRefresh,
           let cached = balanceLock.withLock({ cachedApiBalanceByProfileId[profileId] }),
           Date().timeIntervalSince(cached.date) < balanceCacheTTL {
            return cached.value
        }
        // (uid, montant, date de validité) par compte ; montant nil = échec de lecture.
        let perAccount = await withTaskGroup(
            of: (uid: String, reading: (Double, Date)?).self,
            returning: [(uid: String, reading: (Double, Date)?)].self
        ) { group in
            for eb in ebAccounts {
                group.addTask {
                    // Credentials du profil demandé (pas forcément l'actif) : le BGTask
                    // rafraîchit aussi les soldes des autres profils.
                    if case .success(let balances) = await fetchBalances(accountUid: eb.uid, profileId: profileId.uuidString),
                       let preferred = preferredBalance(from: balances),
                       let value = Double(preferred.amount) {
                        return (eb.uid, (value, balanceValidityDate(preferred)))
                    }
                    return (eb.uid, nil)
                }
            }
            var values: [(uid: String, reading: (Double, Date)?)] = []
            for await value in group { values.append(value) }
            return values
        }
        // Journal des soldes (reliquat exact) : uniquement si tous les comptes ont répondu.
        let readings = perAccount.compactMap(\.reading)
        // Aucune réponse : échec (0), sans le mettre en cache — sinon les 5 min suivantes échoueraient aussi.
        guard !readings.isEmpty else { return 0 }

        // Un compte muet compterait pour 0 € et fausserait le total : reprendre son dernier solde connu.
        let lastKnownKey = ProfileStore.defaultsKey("lastKnownAccountBalances", profileId: profileId)
        var lastKnown = (UserDefaults.standard.dictionary(forKey: lastKnownKey) as? [String: Double]) ?? [:]
        let result = totalBalance(readings: perAccount.map { ($0.uid, $0.reading?.0) }, lastKnown: lastKnown)
        for (uid, reading) in perAccount {
            if let reading { lastKnown[uid] = reading.0 }
        }
        UserDefaults.standard.set(lastKnown, forKey: lastKnownKey)

        if readings.count == ebAccounts.count, let validAt = readings.map(\.1).min() {
            BankBalanceJournal.record(result, at: validAt, profileId: profileId)
        }
        balanceLock.withLock {
            cachedApiBalanceByProfileId[profileId] = (value: result, date: Date())
        }
        return result
    }

    /// Fait comme si le solde en mémoire avait dépassé sa durée de validité.
    static func expireBalanceCache(profileId: UUID) {
        balanceLock.withLock { cachedApiBalanceByProfileId[profileId] = nil }
    }

    /// Somme des soldes ; un compte sans réponse garde son dernier solde connu.
    static func totalBalance(readings: [(uid: String, value: Double?)], lastKnown: [String: Double]) -> Double {
        readings.reduce(0) { $0 + ($1.value ?? lastKnown[$1.uid] ?? 0) }
    }

    // MARK: - Transactions

    static func fetchTransactions(
        accountUid: String,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        profileId: String? = nil
    ) async -> Result<[EBTransaction], EnableBankingError> {
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        dateFmt.locale = Locale(identifier: "en_US_POSIX")

        var allTransactions: [EBTransaction] = []
        var continuationKey: String? = nil

        repeat {
            var comps = URLComponents(string: "\(apiRoot)/accounts/\(accountUid)/transactions")
            var items: [URLQueryItem] = []
            if let from = dateFrom { items.append(URLQueryItem(name: "date_from", value: dateFmt.string(from: from))) }
            if let to = dateTo { items.append(URLQueryItem(name: "date_to", value: dateFmt.string(from: to))) }
            if let key = continuationKey { items.append(URLQueryItem(name: "continuation_key", value: key)) }
            if !items.isEmpty { comps?.queryItems = items }

            guard let url = comps?.url,
                  let req = authorizedRequest(url: url, profileId: profileId) else {
                return .failure(.notConfigured)
            }

            do {
                let (data, httpResponse) = try await send(req)
                let statusCode = (httpResponse as? HTTPURLResponse)?.statusCode ?? 0

                if statusCode == 401 || statusCode == 403 {
                    return .failure(.notAuthenticated)
                }

                // HTTP 429 : parse Retry-After, attend, puis réessaie une fois.
                if statusCode == 429 {
                    let retryAfter = (httpResponse as? HTTPURLResponse)
                        .flatMap { $0.value(forHTTPHeaderField: "Retry-After") }
                        .flatMap { Double($0) } ?? 60.0
                    let waitSeconds = min(retryAfter, 60.0)  // cap à 60s pour l'UX
                    AppLogger.network.warning("Enable Banking rate limited (429) — attente \(Int(waitSeconds))s avant retry")
                    try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
                    // Deuxième tentative sans retry supplémentaire
                    guard let req2 = authorizedRequest(url: url, profileId: profileId) else { return .failure(.notConfigured) }
                    let (data2, resp2) = try await send(req2)
                    let code2 = (resp2 as? HTTPURLResponse)?.statusCode ?? 0
                    guard code2 == 200,
                          let json2 = try? JSONSerialization.jsonObject(with: data2) as? [String: Any] else {
                        AppLogger.network.error("Enable Banking rate limit retry échoué (HTTP \(code2))")
                        return .failure(.rateLimited)
                    }
                    let txs2 = parseTransactions(from: json2)
                    allTransactions.append(contentsOf: txs2)
                    continuationKey = json2["continuation_key"] as? String
                    continue
                }

                guard statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return .failure(.invalidResponse)
                }

                let txs = parseTransactions(from: json)
                allTransactions.append(contentsOf: txs)
                continuationKey = json["continuation_key"] as? String
            } catch {
                return .failure(.network(error))
            }
        } while continuationKey != nil && !continuationKey!.isEmpty

        allTransactions.sort { $0.parsedDate > $1.parsedDate }

        return .success(allTransactions)
    }

    /// Debug brut : récupère les pages JSON successives de `GET /accounts/{account_id}/transactions`
    /// (sans parser dans EBTransaction). Utile pour vérifier si `booking_date` / `value_date` / etc.
    /// sont bien `null` côté API.
    static func fetchTransactionsRawListDebug(
        accountUid: String,
        dateFrom: Date? = nil,
        dateTo: Date? = nil,
        maxPages: Int = 20
    ) async -> Result<String, EnableBankingError> {
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        dateFmt.locale = Locale(identifier: "en_US_POSIX")

        var rawPages: [String] = []
        var continuationKey: String? = nil
        var page = 0

        repeat {
            page += 1
            var comps = URLComponents(string: "\(apiRoot)/accounts/\(accountUid)/transactions")
            var items: [URLQueryItem] = []
            if let from = dateFrom { items.append(URLQueryItem(name: "date_from", value: dateFmt.string(from: from))) }
            if let to = dateTo { items.append(URLQueryItem(name: "date_to", value: dateFmt.string(from: to))) }
            if let key = continuationKey { items.append(URLQueryItem(name: "continuation_key", value: key)) }
            if !items.isEmpty { comps?.queryItems = items }

            guard let url = comps?.url,
                  let req = authorizedRequest(url: url) else {
                return .failure(.notConfigured)
            }

            do {
                let (data, response) = try await send(req)
                let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                if statusCode == 401 || statusCode == 403 {
                    return .failure(.notAuthenticated)
                }
                guard statusCode == 200 else {
                    if let errStr = parseEnableBankingErrorBody(data) {
                        return .failure(.apiError(errStr))
                    }
                    return .failure(.apiError("HTTP \(statusCode) — réponse invalide"))
                }

                let raw = String(data: data, encoding: .utf8) ?? ""
                rawPages.append(raw)

                // Continuer si possible (sans stocker les transactions).
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    break
                }
                continuationKey = json["continuation_key"] as? String
            } catch {
                return .failure(.network(error))
            }

            if page >= maxPages { break }
        } while continuationKey != nil && !continuationKey!.isEmpty

        // Important pour debug : ne pas ajouter de séparateur ni de préfixe.
        // On colle simplement les réponses JSON brutes des pages successives.
        return .success(rawPages.joined(separator: ""))
    }

    private static let dateFieldKeysBooking = ["booking_date", "bookingDate", "booking_date_time", "bookingDateTime", "accounting_date", "accountingDate", "booked_date", "bookedDate"]
    private static let dateFieldKeysValue = ["value_date", "valueDate", "value_date_time", "valueDateTime", "effective_date", "effectiveDate", "settlement_date", "settlementDate"]
    private static let dateFieldKeysTransaction = ["transaction_date", "transactionDate", "trade_date", "tradeDate", "acquisition_date", "acquisitionDate", "purchase_date", "purchaseDate"]
    private static let entryRefKeys = ["entry_reference", "entryReference", "entry_ref", "entryRef", "bank_transaction_reference", "bankTransactionReference"]
    private static let transactionIdKeys = ["transaction_id", "transactionId", "resource_id", "resourceId"]
    private static let referenceNumberKeys = ["reference_number", "referenceNumber", "end_to_end_id", "endToEndId"]
    private static let apiNoteKeys = ["note", "additional_information", "additionalInformation", "additional_remittance_information", "additionalRemittanceInformation"]

    struct EBTransactionDetailsDebug {
        let status: String?
        let bookingDateRaw: String?
        let valueDateRaw: String?
        let transactionDateRaw: String?
        let entryReferenceRaw: String?
        let transactionIdRaw: String?
        let referenceNumberRaw: String?
        let apiNoteRaw: String?
        let responseKeysSample: String?
        let rawJSON: String?
    }

    /// Test debug : appelle `GET /accounts/{account_id}/transactions/{transaction_id}` pour voir
    /// si Enable Banking fournit (ou non) une date prévue (booking/value/transaction) pour un `OTHR/PDNG`.
    static func fetchTransactionDetailsDebug(accountUid: String, transactionId: String) async -> Result<EBTransactionDetailsDebug, EnableBankingError> {
        guard let url = URL(string: "\(apiRoot)/accounts/\(accountUid)/transactions/\(transactionId)") else {
            return .failure(.invalidResponse)
        }
        guard let req = authorizedRequest(url: url) else {
            return .failure(.notConfigured)
        }

        do {
            let (data, response) = try await send(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 || statusCode == 403 {
                return .failure(.notAuthenticated)
            }
            guard statusCode == 200 else {
                if let errStr = parseEnableBankingErrorBody(data) {
                    return .failure(.apiError(errStr))
                }
                return .failure(.apiError("HTTP \(statusCode) — réponse invalide"))
            }

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(.invalidResponse)
            }

            let m = mergedTransactionRow(json)
            let keysSample = String(m.keys.sorted().joined(separator: ",").prefix(500))

            let statusStr = firstNonEmptyString(in: m, keys: ["status", "transaction_status", "transactionStatus"])
            let bookingDate = firstNonEmptyString(in: m, keys: dateFieldKeysBooking)
            let valueDate = firstNonEmptyString(in: m, keys: dateFieldKeysValue)
            let transactionDate = firstNonEmptyString(in: m, keys: dateFieldKeysTransaction)
            let entryRef = firstNonEmptyString(in: m, keys: entryRefKeys)
            let tid = firstNonEmptyString(in: m, keys: transactionIdKeys)
            let refNum = firstNonEmptyString(in: m, keys: referenceNumberKeys)
            let apiNoteStr = firstNonEmptyString(in: m, keys: apiNoteKeys)

            let rawJSON = String(data: data, encoding: .utf8)
            return .success(
                EBTransactionDetailsDebug(
                    status: statusStr,
                    bookingDateRaw: bookingDate,
                    valueDateRaw: valueDate,
                    transactionDateRaw: transactionDate,
                    entryReferenceRaw: entryRef,
                    transactionIdRaw: tid,
                    referenceNumberRaw: refNum,
                    apiNoteRaw: apiNoteStr,
                    responseKeysSample: keysSample,
                    rawJSON: rawJSON
                )
            )
        } catch {
            return .failure(.network(error))
        }
    }

    /// Fusionne des objets imbriqués parfois utilisés par des ASPSP (clés racine + `transaction` / `data` / …).
    private static func mergedTransactionRow(_ raw: [String: Any]) -> [String: Any] {
        var m = raw
        for nestedKey in ["transaction", "data", "payload", "details", "body"] {
            guard let inner = raw[nestedKey] as? [String: Any] else { continue }
            for (k, v) in inner where m[k] == nil {
                m[k] = v
            }
        }
        return m
    }

    /// Convertit une valeur JSON Enable Banking en chaîne exploitable (dates, références, etc.).
    /// Gère `null`, chaînes, objets `{ "date": "…" }`, tableaux à un élément, et variantes de clés imbriquées.
    private static func coerceJSONValueToString(_ v: Any) -> String? {
        if v is NSNull { return nil }
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : s
        }
        if let sub = v as? [String: Any] {
            let nestedKeys = ["date", "Date", "datetime", "dateTime", "content", "value", "instant", "booking_date", "value_date", "transaction_date"]
            for nk in nestedKeys {
                if let inner = sub[nk], let s = coerceJSONValueToString(inner) { return s }
            }
            let stringChildren = sub.values.compactMap { $0 as? String }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if let first = stringChildren.first { return first }
            return nil
        }
        if let arr = v as? [Any], arr.count == 1, let first = arr.first {
            return coerceJSONValueToString(first)
        }
        return nil
    }

    /// Première valeur texte non vide parmi plusieurs clés.
    private static func firstNonEmptyString(in dict: [String: Any], keys: [String]) -> String? {
        for k in keys {
            guard let v = dict[k] else { continue }
            if let s = coerceJSONValueToString(v) { return s }
        }
        return nil
    }

    private static func parseTransactions(from json: [String: Any]) -> [EBTransaction] {
        guard let rawTxs = json["transactions"] as? [[String: Any]] else { return [] }
        return rawTxs.compactMap { raw -> EBTransaction? in
            let m = mergedTransactionRow(raw)
            let keysSample = String(m.keys.sorted().joined(separator: ",").prefix(500))

            let amountObj = (m["transaction_amount"] as? [String: Any]) ?? (m["transactionAmount"] as? [String: Any])
            let amount = amountObj?["amount"] as? String ?? "0"
            let currency = amountObj?["currency"] as? String ?? "EUR"
            let creditor = m["creditor"] as? [String: Any] ?? raw["creditor"] as? [String: Any]
            let debtor = m["debtor"] as? [String: Any] ?? raw["debtor"] as? [String: Any]
            let creditorAccount = (m["creditor_account"] as? [String: Any]) ?? (m["creditorAccount"] as? [String: Any])
            let creditorIban = (creditorAccount?["iban"] as? String) ?? (creditorAccount?["identification"] as? String)
            let remittance = (m["remittance_information"] as? [String]) ?? (m["remittanceInformation"] as? [String])

            let bookingDate = firstNonEmptyString(in: m, keys: dateFieldKeysBooking)
            let valueDate = firstNonEmptyString(in: m, keys: dateFieldKeysValue)
            let transactionDate = firstNonEmptyString(in: m, keys: dateFieldKeysTransaction)
            let refNum = firstNonEmptyString(in: m, keys: referenceNumberKeys)
            let apiNoteStr = firstNonEmptyString(in: m, keys: apiNoteKeys)
            let tid = firstNonEmptyString(in: m, keys: transactionIdKeys)
            let eref = firstNonEmptyString(in: m, keys: entryRefKeys)
            let statusStr = firstNonEmptyString(in: m, keys: ["status", "transaction_status", "transactionStatus"])
                ?? (m["status"] as? String) ?? (m["transaction_status"] as? String) ?? (m["transactionStatus"] as? String)

            if let st = statusStr?.uppercased(), st == "OTHR" || st == "PDNG" {
                if bookingDate == nil && valueDate == nil && transactionDate == nil {
                    AppLogger.data.info("EB parse: \(st) sans date brute — clés: \(keysSample)")
                }
            }

            return EBTransaction(
                transactionId: tid,
                entryReference: eref,
                amount: amount,
                currency: currency,
                creditDebitIndicator: (m["credit_debit_indicator"] as? String) ?? (m["creditDebitIndicator"] as? String),
                status: statusStr,
                bookingDate: bookingDate,
                valueDate: valueDate,
                transactionDate: transactionDate,
                remittanceInformation: remittance,
                creditorName: creditor?["name"] as? String,
                debtorName: debtor?["name"] as? String,
                creditorAccountIban: creditorIban?.trimmingCharacters(in: .whitespaces).isEmpty == false ? creditorIban : nil,
                referenceNumber: refNum?.isEmpty == false ? refNum : nil,
                apiNote: apiNoteStr?.isEmpty == false ? apiNoteStr : nil,
                responseKeysSample: keysSample
            )
        }
    }

    // MARK: - Déconnexion

    static func disconnect(profileId: String) {
        clearSessionValidUntil(profileId: profileId)
        _ = KeychainHelper.deleteEBSessionId(profileId: profileId)
        _ = KeychainHelper.deleteEBAccounts(profileId: profileId)
    }

    static func fullReset() {
        for profile in ProfileStore.shared.profiles {
            let pid = profile.id.uuidString
            clearSessionValidUntil(profileId: pid)
            _ = KeychainHelper.deleteEBAppId(profileId: pid)
            _ = KeychainHelper.deleteEBPrivateKey(profileId: pid)
            _ = KeychainHelper.deleteEBSessionId(profileId: pid)
            _ = KeychainHelper.deleteEBAccounts(profileId: pid)
        }
        _ = KeychainHelper.deleteLegacyEBAppAndKey()
    }
}

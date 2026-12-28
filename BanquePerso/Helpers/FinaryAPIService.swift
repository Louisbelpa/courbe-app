import Foundation
import SwiftData
import os

// MARK: - Modèles de réponse API Finary

// MARK: - Position boursière (ligne d'un compte PEA/CTO)

struct FinaryPosition: Identifiable, Codable {
    let id: String
    let securityName: String
    let symbol: String?
    let isin: String?
    let securityType: String?
    let quantity: Double
    let currentPrice: Double
    let buyingPrice: Double
    let valuation: Double
    /// Plus-value latente en € (valuation - costBasis).
    let unrealizedPnl: Double
    /// Plus-value latente en % (0.15 = 15%).
    let unrealizedPnlRate: Double
    /// Date du cours public utilisé ; nil si le montant est celui de Finary.
    var quotedAt: Date?

    var costBasis: Double { quantity * buyingPrice }
    var gainLossColor: Bool { unrealizedPnl >= 0 }

    /// Même ligne au nouveau cours : la quantité et le prix d'achat ne changent pas.
    func revalued(price: Double, at date: Date) -> FinaryPosition {
        let value = quantity * price
        let gain = unrealizedPnl + value - valuation
        return FinaryPosition(
            id: id, securityName: securityName, symbol: symbol, isin: isin,
            securityType: securityType, quantity: quantity, currentPrice: price,
            buyingPrice: buyingPrice, valuation: value,
            unrealizedPnl: gain, unrealizedPnlRate: costBasis > 0 ? gain / costBasis : unrealizedPnlRate,
            quotedAt: date
        )
    }
}

struct FinaryHoldingAccount: Codable {
    let id: String
    let name: String
    let balance: Double
    let type: String?
    let bankAccountType: BankAccountTypeFinary?
    let institution: FinaryInstitution?
    let currency: FinaryCurrency

    struct BankAccountTypeFinary: Codable {
        let name: String
    }
    struct FinaryInstitution: Codable {
        let name: String
    }
    struct FinaryCurrency: Codable {
        let code: String
    }

    enum CodingKeys: String, CodingKey {
        case id, name, balance, type
        case bankAccountType = "bank_account_type"
        case institution, currency
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // id peut être Int ou String selon les versions de l'API
        if let intId = try? c.decode(Int.self, forKey: .id) {
            id = String(intId)
        } else {
            id = try c.decode(String.self, forKey: .id)
        }
        name     = try c.decode(String.self, forKey: .name)
        balance  = (try? c.decode(Double.self, forKey: .balance)) ?? 0
        type     = try? c.decode(String.self, forKey: .type)
        bankAccountType = try? c.decode(BankAccountTypeFinary.self, forKey: .bankAccountType)
        institution     = try? c.decode(FinaryInstitution.self, forKey: .institution)
        currency = (try? c.decode(FinaryCurrency.self, forKey: .currency)) ?? FinaryCurrency(code: "EUR")
    }
}

// MARK: - Erreurs

enum FinaryAPIError: Error, LocalizedError {
    case notAuthenticated
    case networkError(Error)
    case invalidResponse
    case authFailed(String)
    case needsMFA(signInId: String, mfaStrategy: String)

    var errorDescription: String? {
        switch self {
        case .notAuthenticated:      return "Non connecté à Finary"
        case .networkError(let e):   return "Erreur réseau : \(e.localizedDescription)"
        case .invalidResponse:       return "Réponse inattendue de Finary"
        case .authFailed(let msg):   return msg
        case .needsMFA:              return "Authentification à deux facteurs requise"
        }
    }
}

// MARK: - Service

enum FinaryAPIService {
    private static let clerkRoot = "https://clerk.finary.com"
    private static let apiRoot   = "https://api.finary.com"
    private static let appRoot   = "https://app.finary.com"

    static var hasToken: Bool {
        guard let jwt = KeychainHelper.loadFinaryJWT() else { return false }
        return !isJWTExpired(jwt)
    }

    /// True si un JWT Finary existe dans le Keychain (même expiré).
    /// Utiliser pour les guards UI « l'utilisateur s'est déjà connecté à Finary ».
    /// Le JWT sera renouvelé automatiquement via `refreshJWT()` avant chaque appel API.
    static var hasStoredToken: Bool {
        KeychainHelper.loadFinaryJWT() != nil
    }

    /// Décode le claim `exp` d'un JWT sans librairie externe.
    static func isJWTExpired(_ jwt: String) -> Bool {
        guard let exp = jwtExpirationDate(jwt) else { return true }
        return exp < Date()
    }

    private static func jwtExpirationDate(_ jwt: String) -> Date? {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = claims["exp"] as? TimeInterval else { return nil }
        return Date(timeIntervalSince1970: exp)
    }

    // MARK: - Helpers requêtes Clerk

    /// Construit une requête GET Clerk avec les headers communs (cookies gérés par URLSession).
    private static func clerkGetRequest(url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(appRoot, forHTTPHeaderField: "Origin")
        req.setValue("\(appRoot)/", forHTTPHeaderField: "Referer")
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        return req
    }

    /// Construit une requête Clerk avec les headers communs.
    private static func clerkRequest(url: URL, formParams: [String: String]) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        // Clerk attend du form-urlencoded (pas du JSON)
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(appRoot, forHTTPHeaderField: "Origin")
        req.setValue("\(appRoot)/", forHTTPHeaderField: "Referer")
        req.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        var comps = URLComponents()
        comps.queryItems = formParams.map { URLQueryItem(name: $0.key, value: $0.value) }
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        return req
    }

    // MARK: Connexion email + mot de passe (flux Clerk en 2 étapes)

    static func signIn(email: String, password: String) async -> Result<Void, FinaryAPIError> {
        // Pré-vol : initialiser la session Clerk (nécessaire pour obtenir les cookies __client / __session).
        if let initURL = URL(string: "\(clerkRoot)/v1/client?_clerk_js_version=5.0.0") {
            var initReq = URLRequest(url: initURL)
            initReq.setValue("application/json", forHTTPHeaderField: "Accept")
            initReq.setValue(appRoot, forHTTPHeaderField: "Origin")
            initReq.setValue("\(appRoot)/", forHTTPHeaderField: "Referer")
            initReq.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                forHTTPHeaderField: "User-Agent"
            )
            _ = try? await URLSession.shared.data(for: initReq)
        }

        // Étape 1 : créer le sign-in avec l'identifiant
        guard let url1 = URL(string: "\(clerkRoot)/v1/client/sign_ins?_clerk_js_version=5.0.0") else {
            return .failure(.invalidResponse)
        }
        let req1 = clerkRequest(url: url1, formParams: ["identifier": email])
        do {
            let (data1, _) = try await URLSession.shared.data(for: req1)
            guard let json1 = try? JSONSerialization.jsonObject(with: data1) as? [String: Any] else {
                return .failure(.invalidResponse)
            }
            // Erreur explicite (mauvais identifiant, etc.)
            if let errors = json1["errors"] as? [[String: Any]], let first = errors.first,
               let msg = first["long_message"] as? String ?? first["message"] as? String {
                return .failure(.authFailed(msg))
            }
            // La clé peut être "response" ou "sign_in" selon les versions Clerk
            let responseObj = json1["response"] as? [String: Any] ?? json1["sign_in"] as? [String: Any]
            guard let signInId = responseObj?["id"] as? String else {
                return .failure(.invalidResponse)
            }
            let signInStatus = responseObj?["status"] as? String ?? ""
            // Si déjà complété (session réutilisée), on peut extraire le JWT directement
            if signInStatus == "complete" {
                return parseClerkSignInResponse(data1)
            }
            guard signInStatus == "needs_first_factor" else {
                return .failure(.invalidResponse)
            }

            // Étape 2 : tenter le premier facteur (mot de passe)
            guard let url2 = URL(string: "\(clerkRoot)/v1/client/sign_ins/\(signInId)/attempt_first_factor?_clerk_js_version=5.0.0") else {
                return .failure(.invalidResponse)
            }
            let req2 = clerkRequest(url: url2, formParams: ["strategy": "password", "password": password])
            let (data2, _) = try await URLSession.shared.data(for: req2)
            return parseClerkSignInResponse(data2)
        } catch {
            return .failure(.networkError(error))
        }
    }

    // MARK: Second facteur (TOTP ou code SMS/email)

    static func attemptMFA(signInId: String, code: String, strategy: String = "totp") async -> Result<Void, FinaryAPIError> {
        guard let url = URL(string: "\(clerkRoot)/v1/client/sign_ins/\(signInId)/attempt_second_factor?_clerk_js_version=5.0.0") else {
            return .failure(.invalidResponse)
        }
        let req = clerkRequest(url: url, formParams: ["strategy": strategy, "code": code])
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            return parseClerkSignInResponse(data)
        } catch {
            return .failure(.networkError(error))
        }
    }

    static func signOut() {
        _ = KeychainHelper.deleteFinaryJWT()
    }

    /// Supprime tout ce qui permet une reconnexion automatique : JWT Keychain + cookies de session Clerk (URLSession).
    /// À appeler lors d’une « suppression de toutes les données » pour un vrai clean install.
    static func clearAllSessionData() {
        _ = KeychainHelper.deleteFinaryJWT()
        _ = KeychainHelper.deleteFinaryClerkCookies()
        let storage = HTTPCookieStorage.shared
        let domains = ["https://clerk.finary.com", "https://api.finary.com", "https://app.finary.com"]
        for domain in domains {
            guard let url = URL(string: domain) else { continue }
            storage.cookies(for: url)?.forEach { storage.deleteCookie($0) }
        }
        // Cookies peuvent être associés au domaine sans sous-URL ; parcourir tous les cookies.
        storage.cookies?.filter { $0.domain.contains("finary.com") }.forEach { storage.deleteCookie($0) }
    }

    // MARK: Rafraîchissement JWT via cookies de session Clerk

    /// Les JWTs Clerk expirent très rapidement (~1 min). Cette fonction utilise les cookies
    /// de session persistants (stockés par URLSession) pour obtenir un JWT frais sans re-login.
    /// Retourne true si un nouveau JWT a été sauvegardé.
    /// Rafraîchit le JWT Clerk avec retry (3 tentatives, backoff exponentiel).
    /// Abandonne immédiatement sur 401/403 (session invalide → re-login nécessaire).
    private static var refreshTask: Task<Bool, Never>?

    @discardableResult
    static func refreshJWT() async -> Bool {
        if let existing = refreshTask {
            return await existing.value
        }
        let task = Task<Bool, Never> {
            defer { refreshTask = nil }
            // Restaurer les cookies Clerk depuis le Keychain (iOS peut les purger en arrière-plan)
            KeychainHelper.restoreFinaryClerkCookies()
            guard let url = URL(string: "\(clerkRoot)/v1/client?_clerk_js_version=5.0.0") else { return false }
            let maxAttempts = 3
            for attempt in 0..<maxAttempts {
                if attempt > 0 {
                    let delay = UInt64(pow(2.0, Double(attempt - 1))) * 1_000_000_000
                    try? await Task.sleep(nanoseconds: delay)
                }
                let req = clerkGetRequest(url: url)
                guard let (data, response) = try? await URLSession.shared.data(for: req) else {
                    continue
                }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 401 || status == 403 {
                    AppLogger.api.warning("refreshJWT: \(status) — session invalide, abandon.")
                    return false
                }
                if case .success = parseClerkSignInResponse(data) {
                    return true
                }
            }
            AppLogger.api.error("refreshJWT: échec après \(maxAttempts) tentatives.")
            return false
        }
        refreshTask = task
        return await task.value
    }

    /// Effectue une requête authentifiée avec retry automatique sur 401 (rafraîchissement JWT).
    private static func authenticatedRequest(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            let refreshed = await refreshJWT()
            if refreshed {
                var retryRequest = request
                if let jwt = KeychainHelper.loadFinaryJWT() {
                    retryRequest.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
                }
                return try await URLSession.shared.data(for: retryRequest)
            }
        }
        return (data, response)
    }

    // MARK: Récupération des comptes

    static func fetchHoldingsAccounts() async -> Result<[FinaryHoldingAccount], FinaryAPIError> {
        await refreshJWT()

        guard let jwt = KeychainHelper.loadFinaryJWT() else {
            return .failure(.notAuthenticated)
        }
        guard let url = URL(string: "\(apiRoot)/users/me/holdings_accounts") else {
            return .failure(.invalidResponse)
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await authenticatedRequest(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

            if statusCode == 401 {
                return .failure(.notAuthenticated)
            }
            if statusCode >= 400 {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msg  = json["message"] as? String ?? json["error"] as? String {
                    return .failure(.authFailed("Finary API \(statusCode): \(msg)"))
                }
                return .failure(.authFailed("Finary API erreur \(statusCode)"))
            }
            struct Envelope: Decodable {
                let result: [FinaryHoldingAccount]
            }
            let envelope = try JSONDecoder().decode(Envelope.self, from: data)
            return .success(envelope.result)
        } catch {
            return .failure(.networkError(error))
        }
    }

    // MARK: Positions d'un compte (PEA, CTO…)

    struct FinarySecuritiesResult {
        let positions: [FinaryPosition]
        /// Plus-value latente au niveau du compte (depuis l'API).
        let accountUpnl: Double?
        /// Valeur d'achat totale (depuis l'API).
        let accountBuyingValue: Double?
    }

    /// Récupère les lignes boursières d'un compte Finary et les métadonnées du compte (upnl, buying_value).
    static func fetchSecurities(accountId: String) async -> Result<FinarySecuritiesResult, FinaryAPIError> {
        await refreshJWT()
        guard let jwt = KeychainHelper.loadFinaryJWT() else {
            return .failure(.notAuthenticated)
        }

        // /holdings_accounts/{id} retourne les positions dans result.holdings (confirmé)
        // Les sous-paths /holdings et /securities retournent 404
        let candidates: [String] = [
            "\(apiRoot)/users/me/holdings_accounts/\(accountId)",
            "\(apiRoot)/users/me/securities?account_id=\(accountId)",
        ]

        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            guard let (data, response) = try? await authenticatedRequest(req) else { continue }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

            if statusCode == 401 { return .failure(.notAuthenticated) }
            guard statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let items: [[String: Any]] = (json["result"] as? [[String: Any]])
                ?? (json["holdings"] as? [[String: Any]])
                ?? (json["securities"] as? [[String: Any]])
                ?? (json["investments"] as? [[String: Any]])
                ?? []

            if !items.isEmpty {
                return .success(FinarySecuritiesResult(positions: parsePositions(items),
                                                       accountUpnl: nil, accountBuyingValue: nil))
            }

            // Le compte lui-même peut contenir ses positions imbriquées + upnl/buying_value
            if let result = json["result"] as? [String: Any] {
                let nested: [[String: Any]] = (result["holdings"] as? [[String: Any]])
                    ?? (result["securities"] as? [[String: Any]])
                    ?? []
                let upnl        = result["upnl"]         as? Double ?? result["display_upnl"]         as? Double
                let buyingValue = result["buying_value"] as? Double ?? result["display_buying_value"]  as? Double
                if !nested.isEmpty {
                    return .success(FinarySecuritiesResult(positions: parsePositions(nested),
                                                           accountUpnl: upnl, accountBuyingValue: buyingValue))
                }
            }
        }
        return .success(FinarySecuritiesResult(positions: [], accountUpnl: nil, accountBuyingValue: nil))
    }

    private static func parsePositions(_ items: [[String: Any]]) -> [FinaryPosition] {
        items.compactMap { item in
            let security  = item["security"] as? [String: Any]
            let rawId     = item["id"]
            let id        = (rawId as? String) ?? (rawId.map { "\($0)" } ?? UUID().uuidString)
            let name      = security?["name"] as? String
                         ?? item["name"] as? String
                         ?? item["label"] as? String
                         ?? "—"
            let symbol    = security?["symbol"] as? String ?? item["symbol"] as? String
            let isin      = security?["isin"] as? String  ?? item["isin"]   as? String
            let secType   = security?["type"] as? String  ?? item["type"]   as? String
            let qty       = (item["quantity"]      as? Double) ?? 0
            let curPrice  = (item["current_price"] as? Double)
                         ?? (item["unitvalue"]     as? Double) ?? 0
            let buyPrice  = (item["buying_price"]  as? Double)
                         ?? (item["unitprice"]     as? Double) ?? 0
            let valuation = (item["valuation"]     as? Double) ?? qty * curPrice
            let pnl       = (item["unrealized_pnl"]  as? Double) ?? (valuation - qty * buyPrice)
            let pnlRate   = (item["unrealized_pnl_rate"] as? Double)
                         ?? (buyPrice > 0 ? (curPrice - buyPrice) / buyPrice : 0)
            return FinaryPosition(
                id: id, securityName: name, symbol: symbol, isin: isin,
                securityType: secType, quantity: qty, currentPrice: curPrice,
                buyingPrice: buyPrice, valuation: valuation,
                unrealizedPnl: pnl, unrealizedPnlRate: pnlRate
            )
        }
    }

    /// Date minimale pour un import incrémental (dernière tx − 2 jours, ou 1er janvier de l'année).
    @MainActor
    static func incrementalSyncMinDate(modelContext: ModelContext) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year], from: Date())
        comps.month = 1
        comps.day = 1
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        let fallback = cal.date(from: comps) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let latest = (try? modelContext.fetch(descriptor))?.first else { return fallback }
        let incremental = cal.date(byAdding: .day, value: -2, to: latest.date) ?? fallback
        return incremental > fallback ? incremental : fallback
    }

    // MARK: - Catégorisation automatique (délègue à TransactionClassifier — SOURCE UNIQUE)

    static func suggestExpenseCategoryName(wording: String, rawWording: String? = nil) -> String {
        TransactionClassifier.suggestExpenseCategoryName(wording: wording, rawWording: rawWording)
    }

    static func suggestIncomeSource(label: String) -> IncomeSource? {
        TransactionClassifier.suggestIncomeSource(label: label)
    }

    static func fetchOrCreateCategory(name: String, context: ModelContext) throws -> Category? {
        var descriptor = FetchDescriptor<Category>(predicate: #Predicate<Category> { $0.name == name })
        descriptor.fetchLimit = 1
        if let existing = try context.fetch(descriptor).first { return existing }
        if let template = Category.defaults.first(where: { $0.name == name }) {
            let newCat = Category(name: template.name, icon: template.icon, colorHex: template.colorHex, isDefault: template.isDefault, sortOrder: template.sortOrder)
            context.insert(newCat)
            context.safeSave()
            return newCat
        }
        return nil
    }

    // MARK: Résumé portefeuille par période

    struct FinaryPortfolioSummary {
        let period: String
        /// Valorisation totale tous actifs Finary confondus.
        let totalAmount: Double
        /// Variation sur la période en € (nil si non disponible / compte free).
        let periodEvolution: Double?
        /// Variation sur la période en % (nil si non disponible).
        let periodEvolutionPercent: Double?
        /// Valorisation des comptes d'investissement uniquement (PEA, CTO…).
        let investmentAmount: Double?
        /// Variation des comptes d'investissement sur la période en €.
        let investmentPeriodEvolution: Double?
        /// Variation des comptes d'investissement sur la période en %.
        let investmentPeriodEvolutionPercent: Double?
    }

    /// Récupère les données de performance globale du portefeuille Finary pour une période donnée.
    /// Périodes supportées : "1d", "1w", "1m", "3m", "6m", "1y".
    static func fetchPortfolioSummary(period: String) async -> Result<FinaryPortfolioSummary, FinaryAPIError> {
        await refreshJWT()
        guard let jwt = KeychainHelper.loadFinaryJWT() else { return .failure(.notAuthenticated) }
        guard let url = URL(string: "\(apiRoot)/users/me/portfolio?period=\(period)") else {
            return .failure(.invalidResponse)
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(jwt)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await authenticatedRequest(req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 { return .failure(.notAuthenticated) }
            guard statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let result = json["result"] as? [String: Any],
                  let gross  = result["gross"] as? [String: Any],
                  let total  = gross["total"] as? [String: Any] else {
                return .failure(.invalidResponse)
            }
            let assets = gross["assets"] as? [String: Any]
            let inv    = assets?["investment_accounts"] as? [String: Any]

            let invAmount = inv?["amount"] as? Double
            // "evolution" = variation SUR la période sélectionnée ✓
            // "period_evolution" = cumul depuis l'ouverture du compte ✗
            // "display_value_difference" = idem period_evolution ✗
            let invEvo: Double? = inv?["evolution"] as? Double

            // % calculé depuis la base période (amount - evolution = valeur début de période)
            let invPct: Double? = {
                guard let e = invEvo, let a = invAmount, abs(e) < a, (a - e) > 0 else { return nil }
                return e / (a - e) * 100
            }()

            return .success(FinaryPortfolioSummary(
                period:                          period,
                totalAmount:                     total["amount"]                   as? Double ?? 0,
                periodEvolution:                 total["evolution"]                 as? Double,
                periodEvolutionPercent:          nil,
                investmentAmount:                invAmount,
                investmentPeriodEvolution:       invEvo,
                investmentPeriodEvolutionPercent: invPct
            ))
        } catch {
            return .failure(.networkError(error))
        }
    }

    // MARK: Sync dans SwiftData

    @MainActor
    static func syncAccounts(modelContext: ModelContext, profileId: UUID) async -> Result<Int, FinaryAPIError> {
        let result = await fetchHoldingsAccounts()
        switch result {
        case .failure(let err):
            return .failure(err)
        case .success(let accounts):
            let existing = (try? modelContext.fetch(FetchDescriptor<FinaryAccount>())) ?? []
            let byId = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })

            let book = MarketBook.update(profileId: profileId) { book in
                for account in accounts where account.currency.code == "EUR" {
                    book.receive(balance: account.balance, accountId: account.id)
                }
                if !accounts.isEmpty { book.keepOnly(Set(accounts.map(\.id))) }
            }

            for account in accounts {
                if let stored = byId[account.id] {
                    stored.name         = account.name
                    // Rien de neuf chez Finary : la valeur au cours du jour est gardée.
                    stored.balance      = book.valued(account.id)?.balance ?? account.balance
                    stored.bankName     = account.institution?.name
                    stored.accountType  = account.bankAccountType?.name ?? account.type
                    stored.currencyCode = account.currency.code
                    stored.lastSyncedAt = .now
                } else {
                    modelContext.insert(FinaryAccount(
                        id:           account.id,
                        name:         account.name,
                        balance:      account.balance,
                        bankName:     account.institution?.name,
                        accountType:  account.bankAccountType?.name ?? account.type,
                        currencyCode: account.currency.code
                    ))
                }
            }
            // Supprimer les comptes qui ne sont plus retournés par l'API — sauf réponse vide :
            // l'API non officielle peut renvoyer [] sur un changement de format, et la sync tourne
            // aussi automatiquement depuis la Bourse (perte de isHidden / upnl sinon).
            let returnedIds = Set(accounts.map { $0.id })
            for stored in existing where !accounts.isEmpty && !returnedIds.contains(stored.id) {
                modelContext.delete(stored)
            }
            modelContext.safeSave()
            return .success(accounts.count)
        }
    }

    // MARK: - Parsing interne Clerk (Codable)

    /// `last_active_token` peut être `{ "jwt": "..." }` (objet) ou `"eyJ..."` (string directe).
    private enum FlexibleToken: Decodable {
        case wrapper(jwt: String)
        case raw(String)

        var jwt: String? {
            switch self {
            case .wrapper(let j): return j
            case .raw(let s): return s.hasPrefix("eyJ") ? s : nil
            }
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let obj = try? container.decode(TokenWrapper.self) {
                self = .wrapper(jwt: obj.jwt ?? "")
            } else if let str = try? container.decode(String.self) {
                self = .raw(str)
            } else {
                self = .raw("")
            }
        }

        private struct TokenWrapper: Decodable {
            let jwt: String?
        }
    }

    private struct ClerkSession: Decodable {
        let status: String?
        let lastActiveToken: FlexibleToken?
        let token: String?

        enum CodingKeys: String, CodingKey {
            case status
            case lastActiveToken = "last_active_token"
            case token
        }

        var extractedJWT: String? {
            if let jwt = lastActiveToken?.jwt { return jwt }
            if let t = token, t.hasPrefix("eyJ") { return t }
            return nil
        }
    }

    private struct ClerkError: Decodable {
        let message: String?
        let longMessage: String?
        enum CodingKeys: String, CodingKey {
            case message
            case longMessage = "long_message"
        }
        var displayMessage: String? { longMessage ?? message }
    }

    private struct ClerkMFAFactor: Decodable {
        let strategy: String?
    }

    private struct ClerkSignInBody: Decodable {
        let id: String?
        let status: String?
        let supportedSecondFactors: [ClerkMFAFactor]?
        let sessions: [ClerkSession]?
        let lastActiveToken: FlexibleToken?
        let token: String?

        enum CodingKeys: String, CodingKey {
            case id, status, sessions, token
            case supportedSecondFactors = "supported_second_factors"
            case lastActiveToken = "last_active_token"
        }

        var extractedJWT: String? {
            if let jwt = lastActiveToken?.jwt { return jwt }
            if let t = token, t.hasPrefix("eyJ") { return t }
            if let jwt = sessions?.first?.extractedJWT { return jwt }
            return nil
        }
    }

    private struct ClerkEnvelope: Decodable {
        let response: ClerkSignInBody?
        let client: ClerkSignInBody?
        let errors: [ClerkError]?
    }

    private static func parseClerkSignInResponse(_ data: Data) -> Result<Void, FinaryAPIError> {
        let decoder = JSONDecoder()

        guard let envelope = try? decoder.decode(ClerkEnvelope.self, from: data) else {
            return .failure(.invalidResponse)
        }

        if let first = envelope.errors?.first, let msg = first.displayMessage {
            return .failure(.authFailed(msg))
        }

        if envelope.response?.status == "needs_second_factor" {
            let signInId = envelope.response?.id ?? ""
            let strategy = envelope.response?.supportedSecondFactors?.first?.strategy ?? "totp"
            return .failure(.needsMFA(signInId: signInId, mfaStrategy: strategy))
        }

        let candidates: [ClerkSignInBody?] = [envelope.client, envelope.response]
        for body in candidates {
            if let jwt = body?.extractedJWT {
                _ = KeychainHelper.saveFinaryJWT(jwt)
                // Persister les cookies Clerk dans le Keychain (survit aux purges iOS)
                KeychainHelper.saveFinaryClerkCookies()
                return .success(())
            }
        }

        return .failure(.invalidResponse)
    }
}

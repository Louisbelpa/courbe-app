import Foundation

/// Cours public d'un titre, toujours en euros.
struct MarketQuote: Codable, Equatable {
    let price: Double
    let date: Date
}

/// Lignes de bourse reçues de Finary, gardées sur l'appareil et revalorisées au cours du jour.
/// Finary ne relit la banque qu'avec un code SMS : entre deux relectures, seules les quantités restent justes.
struct MarketBook: Codable {
    /// Dernière lecture d'un compte chez Finary, jamais modifiée par les cours.
    struct Holdings: Codable {
        var balance: Double
        var gain: Double?
        var buyingValue: Double?
        var positions: [FinaryPosition] = []
        /// Jour où ces montants ont été vus pour la première fois : un cours plus ancien n'apporte rien.
        var valuedSince: Date
        /// Jour depuis lequel les quantités n'ont pas bougé.
        var quantitiesSince: Date
    }

    struct Symbol: Codable {
        let name: String?
        let checkedAt: Date
    }

    var accounts: [String: Holdings] = [:]
    var quotes: [String: MarketQuote] = [:]
    var symbols: [String: Symbol] = [:]

    // MARK: - Lecture chez Finary

    mutating func receive(balance: Double, accountId: String, now: Date = Date()) {
        guard var known = accounts[accountId] else {
            accounts[accountId] = Holdings(balance: balance, valuedSince: now, quantitiesSince: now)
            return
        }
        guard abs(known.balance - balance) >= 0.005 else { return }
        // Nouveau montant : les anciennes lignes ne lui correspondent plus. Leurs quantités restent pour la comparaison.
        known.balance = balance
        known.valuedSince = now
        accounts[accountId] = known
        staleAccounts.insert(accountId)
    }

    mutating func receive(positions: [FinaryPosition], gain: Double?, buyingValue: Double?, accountId: String, now: Date = Date()) {
        guard !positions.isEmpty, var known = accounts[accountId] else { return }
        let before = Self.quantities(known.positions)
        if !before.isEmpty, before != Self.quantities(positions) { known.quantitiesSince = now }
        known.positions = positions
        known.gain = gain
        known.buyingValue = buyingValue
        accounts[accountId] = known
        staleAccounts.remove(accountId)
    }

    /// Comptes dont le montant a changé et dont les lignes n'ont pas encore été relues.
    private(set) var staleAccounts: Set<String> = []

    mutating func keepOnly(_ ids: Set<String>) {
        accounts = accounts.filter { ids.contains($0.key) }
        staleAccounts.formIntersection(ids)
    }

    private static func quantities(_ positions: [FinaryPosition]) -> [String: Double] {
        positions.reduce(into: [:]) { $0[$1.isin ?? $1.securityName, default: 0] += $1.quantity }
    }

    // MARK: - Valeur au cours du jour

    struct Valued {
        let balance: Double
        let gain: Double?
        let positions: [FinaryPosition]
    }

    func valued(_ accountId: String) -> Valued? {
        guard let known = accounts[accountId] else { return nil }
        guard !staleAccounts.contains(accountId) else {
            return Valued(balance: known.balance, gain: known.gain, positions: known.positions)
        }
        let positions = known.positions.map { revalued($0, since: known.valuedSince) }
        let change = zip(positions, known.positions).reduce(0) { $0 + $1.0.valuation - $1.1.valuation }
        return Valued(balance: known.balance + change, gain: known.gain.map { $0 + change }, positions: positions)
    }

    private func revalued(_ position: FinaryPosition, since: Date) -> FinaryPosition {
        guard let isin = position.isin, let quote = quotes[isin],
              position.quantity > 0, position.valuation > 0,
              quote.date >= Calendar.current.startOfDay(for: since) else { return position }
        // Division du titre ou mauvais titre : l'écart serait énorme, mieux vaut garder le montant de Finary.
        let ratio = quote.price / (position.valuation / position.quantity)
        guard (0.6...1.7).contains(ratio) else { return position }
        return position.revalued(price: quote.price, at: quote.date)
    }

    /// Titres à demander au service de cours : codes ISIN seulement, jamais de quantité ni de montant.
    func isins(of accountIds: [String]) -> [String] {
        Set(accountIds.flatMap { accounts[$0]?.positions ?? [] }.compactMap(\.isin).filter { $0.count == 12 }).sorted()
    }

    // MARK: - Stockage

    private static func key(_ profileId: UUID) -> String {
        ProfileStore.defaultsKey(UserDefaultsKeys.marketBook, profileId: profileId)
    }

    static func load(profileId: UUID) -> MarketBook {
        UserDefaults.standard.data(forKey: key(profileId)).flatMap { try? JSONDecoder().decode(MarketBook.self, from: $0) } ?? MarketBook()
    }

    @MainActor
    @discardableResult
    static func update(profileId: UUID, _ change: (inout MarketBook) -> Void) -> MarketBook {
        var book = load(profileId: profileId)
        change(&book)
        if let data = try? JSONEncoder().encode(book) { UserDefaults.standard.set(data, forKey: key(profileId)) }
        return book
    }

    static func remove(profileId: UUID) {
        UserDefaults.standard.removeObject(forKey: key(profileId))
    }
}

/// Lecture des cours publics (Yahoo Finance, service non officiel : une panne laisse les derniers montants connus).
enum MarketQuoteService {
    struct Reading {
        var quotes: [String: MarketQuote] = [:]
        var symbols: [String: MarketBook.Symbol] = [:]
    }

    private static let host = "https://query1.finance.yahoo.com"
    /// Un titre introuvable n'est recherché à nouveau qu'une fois par semaine.
    private static let retryDelay: TimeInterval = 7 * 86_400

    /// Session sans cookie ni cache : rien ne relie les demandes entre elles.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
        return URLSession(configuration: configuration)
    }()

    static func fetch(isins: [String], symbols: [String: MarketBook.Symbol]) async -> Reading {
        await withTaskGroup(of: (String, MarketQuote?, MarketBook.Symbol?).self) { group in
            for isin in isins {
                group.addTask { await read(isin: isin, known: symbols[isin]) }
            }
            var reading = Reading()
            for await (isin, quote, symbol) in group {
                if let quote { reading.quotes[isin] = quote }
                if let symbol { reading.symbols[isin] = symbol }
            }
            return reading
        }
    }

    private static func read(isin: String, known: MarketBook.Symbol?) async -> (String, MarketQuote?, MarketBook.Symbol?) {
        if let known {
            if let name = known.name { return (isin, await quote(symbol: name), nil) }
            if Date().timeIntervalSince(known.checkedAt) < retryDelay { return (isin, nil, nil) }
        }
        guard let data = await get("/v1/finance/search", ["q": isin, "quotesCount": "6", "newsCount": "0"]),
              let candidates = parseSymbols(data) else { return (isin, nil, nil) }
        for name in candidates.prefix(3) {
            if let quote = await quote(symbol: name) {
                return (isin, quote, MarketBook.Symbol(name: name, checkedAt: Date()))
            }
        }
        return (isin, nil, MarketBook.Symbol(name: nil, checkedAt: Date()))
    }

    private static func quote(symbol: String) async -> MarketQuote? {
        await get("/v8/finance/chart/\(symbol)", ["range": "1d", "interval": "1d"]).flatMap(parseQuote)
    }

    private static func get(_ path: String, _ query: [String: String]) async -> Data? {
        guard var components = URLComponents(string: host) else { return nil }
        components.path = path
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url,
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // MARK: - Réponses

    /// Places en euros d'abord, Paris en tête. nil si la réponse est illisible.
    static func parseSymbols(_ data: Data) -> [String]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["quotes"] as? [[String: Any]] else { return nil }
        let places = [".PA", ".AS", ".BR", ".DE", ".MI", ".F"]
        func rank(_ symbol: String) -> Int { places.firstIndex { symbol.hasSuffix($0) } ?? places.count }
        return items.compactMap { $0["symbol"] as? String }.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Uniquement un cours en euros : une conversion fausserait la comparaison avec Finary.
    static func parseQuote(_ data: Data) -> MarketQuote? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let chart = json["chart"] as? [String: Any],
              let meta = (chart["result"] as? [[String: Any]])?.first?["meta"] as? [String: Any],
              meta["currency"] as? String == "EUR",
              let price = meta["regularMarketPrice"] as? Double, price > 0,
              let time = meta["regularMarketTime"] as? Double else { return nil }
        return MarketQuote(price: price, date: Date(timeIntervalSince1970: time))
    }
}

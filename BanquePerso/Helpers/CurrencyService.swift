import Foundation

/// Service de gestion multi-devises : conversion, formatage, taux de change.
enum CurrencyService {

    /// Devise par défaut de l'application.
    static let defaultCurrency: CurrencyCode = .eur

    /// Devise sélectionnée par l'utilisateur (UserDefaults).
    static var userCurrency: CurrencyCode {
        get {
            let raw = UserDefaults.standard.string(forKey: "userCurrency") ?? "EUR"
            return CurrencyCode(rawValue: raw) ?? .eur
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "userCurrency")
        }
    }

    /// Devises supportées.
    enum CurrencyCode: String, CaseIterable, Identifiable, Codable {
        case eur = "EUR"
        case usd = "USD"
        case gbp = "GBP"
        case chf = "CHF"
        case cad = "CAD"
        case jpy = "JPY"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .eur: return "€"
            case .usd: return "$"
            case .gbp: return "£"
            case .chf: return "CHF"
            case .cad: return "CA$"
            case .jpy: return "¥"
            }
        }

        var name: String {
            switch self {
            case .eur: return "Euro"
            case .usd: return "Dollar US"
            case .gbp: return "Livre Sterling"
            case .chf: return "Franc Suisse"
            case .cad: return "Dollar Canadien"
            case .jpy: return "Yen Japonais"
            }
        }

        var locale: Locale {
            switch self {
            case .eur: return Locale(identifier: "fr_FR")
            case .usd: return Locale(identifier: "en_US")
            case .gbp: return Locale(identifier: "en_GB")
            case .chf: return Locale(identifier: "fr_CH")
            case .cad: return Locale(identifier: "en_CA")
            case .jpy: return Locale(identifier: "ja_JP")
            }
        }
    }

    /// Taux de change en cache (relatifs à l'EUR). Mis à jour via updateRates().
    private static var cachedRates: [CurrencyCode: Double] = [
        .eur: 1.0,
        .usd: 1.08,
        .gbp: 0.86,
        .chf: 0.97,
        .cad: 1.47,
        .jpy: 162.5,
    ]

    private static let ratesLastUpdatedKey = "currencyRatesLastUpdated"

    /// Convertit un montant d'une devise à une autre.
    static func convert(_ amount: Double, from: CurrencyCode, to: CurrencyCode) -> Double {
        guard from != to else { return amount }
        let fromRate = cachedRates[from] ?? 1.0
        let toRate = cachedRates[to] ?? 1.0
        // Convertir en EUR puis en devise cible
        let amountInEUR = amount / fromRate
        return amountInEUR * toRate
    }

    /// Formate un montant dans la devise donnée.
    static func format(_ amount: Double, currency: CurrencyCode? = nil) -> String {
        let curr = currency ?? userCurrency
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = curr.locale
        formatter.currencyCode = curr.rawValue
        if curr == .jpy {
            formatter.maximumFractionDigits = 0
        }
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount) \(curr.symbol)"
    }

    private static let rateTTL: TimeInterval = 86_400

    /// Met à jour les taux de change depuis l'API ECB (gratuite, sans clé).
    /// TTL de 24h : les taux BCE ne changent qu'une fois par jour.
    static func updateRates() async {
        if let lastUpdate = ratesLastUpdated,
           Date().timeIntervalSince(lastUpdate) < rateTTL { return }

        guard let url = URL(string: "https://api.frankfurter.app/latest?from=EUR") else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rates = json["rates"] as? [String: Double] else { return }

        for code in CurrencyCode.allCases {
            if code == .eur { continue }
            if let rate = rates[code.rawValue] {
                cachedRates[code] = rate
            }
        }
        UserDefaults.standard.set(Date(), forKey: ratesLastUpdatedKey)
        AppLogger.api.debug("Taux de change mis à jour : \(cachedRates.count) devises")
    }

    /// Date de dernière mise à jour des taux.
    static var ratesLastUpdated: Date? {
        UserDefaults.standard.object(forKey: ratesLastUpdatedKey) as? Date
    }

    /// True si les taux n'ont pas été mis à jour depuis plus de 24h.
    static var ratesAreStale: Bool {
        guard let last = ratesLastUpdated else { return true }
        return Date().timeIntervalSince(last) > 24 * 3600
    }
}

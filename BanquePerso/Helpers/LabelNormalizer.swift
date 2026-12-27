import Foundation

/// Normalisation centralisée des libellés de transactions.
///
/// Élimine la duplication entre `TransactionClassifier`, `DashboardViewModel`
/// et `EnableBankingService` en exposant des primitives composables.
/// Chaque site appelle la primitive adaptée à son usage.
enum LabelNormalizer {

    // MARK: - Mémoire des résultats

    /// Les mêmes libellés sont normalisés sans cesse (lignes affichées, dédoublonnage à chaque synchro).
    /// `NSCache` est utilisable depuis n'importe quel thread et se vide seul si la mémoire manque.
    final class Memo {
        private let cache = NSCache<NSString, NSString>()

        init() { cache.countLimit = 10_000 }

        func value(for text: String, compute: (String) -> String) -> String {
            if let known = cache.object(forKey: text as NSString) { return known as String }
            let result = compute(text)
            cache.setObject(result as NSString, forKey: text as NSString)
            return result
        }
    }

    private static let foldMemo = Memo()
    private static let recurringMemo = Memo()
    private static let importMemo = Memo()

    // MARK: - Regex partagées (compilées une seule fois)

    /// Supprime les chiffres d'un libellé.
    private static let digitRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "\\d+")

    /// Collapse les espaces multiples en un seul.
    private static let spaceRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "\\s+")

    /// Supprime le token "CARTE XXXX" en fin de libellé marchand (insensible à la casse).
    private static let cardSuffixRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "\\s+CARTE\\s*\\d*$", options: .caseInsensitive)

    /// Supprime le token "CARTE …" interne (ex. « LIDL CARTE 01/04 »), insensible à la casse.
    private static let carteTokenRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "\\bcarte\\b", options: .caseInsensitive)

    /// Supprime le token "CB*XXXXXX" (carte bancaire numérique).
    private static let cbStarRegex: NSRegularExpression? =
        try? NSRegularExpression(pattern: "cb\\*\\S*", options: .caseInsensitive)

    // MARK: - Primitives publiques

    /// Repli diacritique + minuscules — base commune de toute normalisation.
    static func foldAndLower(_ s: String) -> String {
        foldMemo.value(for: s) { $0.lowercased().folding(options: .diacriticInsensitive, locale: .current) }
    }

    /// Repli diacritique insensible à la casse (sans forcer les minuscules).
    static func foldCaseInsensitive(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }

    /// Supprime le suffixe « CARTE XXXX » en fin de libellé marchand.
    /// Utilisé par Enable Banking pour nettoyer les noms de marchands PSD2.
    static func stripCardSuffix(from s: String) -> String {
        guard let regex = cardSuffixRegex else {
            return s.replacingOccurrences(of: "\\s+CARTE\\s*\\d*$", with: "", options: [.regularExpression, .caseInsensitive])
        }
        let range = NSRange(s.startIndex..., in: s)
        return regex.stringByReplacingMatches(in: s, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Normalisation pour la déduplication des libellés dans DashboardViewModel :
    /// repli diacritique + casse, suppression des chiffres et tokens instables (CARTE, CB*),
    /// collapse des espaces.
    static func normalizedKeyForDeduplication(_ s: String) -> String {
        let folded = foldCaseInsensitive(s)
        let fullRange: (String) -> NSRange = { str in
            NSRange(location: 0, length: (str as NSString).length)
        }

        // Suppression des chiffres
        var cleaned: String
        if let digitRegex {
            cleaned = digitRegex.stringByReplacingMatches(in: folded, range: fullRange(folded), withTemplate: "")
        } else {
            cleaned = folded.replacingOccurrences(of: "\\d+", with: "", options: .regularExpression)
        }

        // Suppression des tokens instables
        if let carteTokenRegex {
            cleaned = carteTokenRegex.stringByReplacingMatches(in: cleaned, range: fullRange(cleaned), withTemplate: " ")
        }
        if let cbStarRegex {
            cleaned = cbStarRegex.stringByReplacingMatches(in: cleaned, range: fullRange(cleaned), withTemplate: " ")
        }

        // Collapse des espaces multiples
        if let spaceRegex {
            cleaned = spaceRegex.stringByReplacingMatches(in: cleaned, range: fullRange(cleaned), withTemplate: " ")
        } else {
            cleaned = cleaned.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        }

        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalisation pour le regroupement des charges récurrentes :
    /// repli diacritique + casse, suppression des chiffres, remplacement de la ponctuation
    /// par des espaces, collapse des espaces.
    static func normalizedKeyForRecurring(_ s: String) -> String {
        recurringMemo.value(for: s) {
            foldCaseInsensitive($0)
                .replacingOccurrences(of: "\\d+", with: "", options: .regularExpression)
                .replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Libellé comparé par le dédoublonnage de l'import : minuscules, sans accents, espaces réduits.
    static func normalizedForImportDedupe(_ s: String) -> String {
        importMemo.value(for: s) {
            $0.lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Normalisation légère pour la classification par mots-clés (TransactionClassifier) :
    /// repli diacritique + minuscules uniquement.
    static func normalizedForKeywordMatch(_ s: String) -> String {
        foldAndLower(s)
    }
}

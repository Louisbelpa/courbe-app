import Foundation

/// Nom lisible d'un libellé bancaire, pour l'affichage seulement : « PRLV CANAL ABONNEMENT » → « Canal Abonnement ».
/// Les rapprochements et les recherches continuent d'utiliser le libellé d'origine.
enum BankLabel {
    private static let cache = NSCache<NSString, NSString>()

    /// Sigles gardés en majuscules.
    private static let acronyms: Set<String> = [
        "EDF", "SFR", "SNCF", "RATP", "CAF", "CPAM", "MGEN", "GMF", "AXA", "TV", "LCL", "CIC", "BNP", "ING", "PEA", "LDD",
        "SAS", "SARL", "SA", "SCI", "URSSAF", "DGFIP", "CB", "CP", "MMA", "TGV", "KFC", "IKEA", "LCF", "BRED", "USA", "TVA"
    ]

    /// Mots techniques de la banque en début de libellé.
    private static let prefixes = [
        #"^F (?=COTIS)"#,
        #"^(PRLV|PRELEVEMENT|PRÉLÈVEMENT)( SEPA)?( RECU| DE)? "#,
        #"^(VIR|VIREMENT)( INST(ANTANE)?)?( SEPA)?( RECU| REÇU| EMIS)?( DE| VERS| POUR)? "#,
        #"^(ACHAT |PAIEMENT )?(CB|CARTE)( \d{2}/\d{2}(/\d{2,4})?)? "#,
        #"^[A-Z0-9]{2,5}\*\s*"#
    ]

    static func pretty(_ raw: String) -> String {
        if let known = cache.object(forKey: raw as NSString) { return known as String }
        let result = clean(raw)
        cache.setObject(result as NSString, forKey: raw as NSString)
        return result
    }

    private static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        for pattern in prefixes { text = removing(pattern, from: text) }
        text = removing(#"\s+CB\*\s?\d+$"#, from: text)
        text = removing(#"^\(?FACTURE\s*:?\s*[A-Z0-9-]*\d[A-Z0-9-]*\)?[\s,;:-]*"#, from: text)
        text = text.replacingOccurrences(of: "*", with: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ()-:;,"))
        guard !text.isEmpty else { return raw }
        // Déjà écrit normalement : ne pas toucher à la casse.
        guard text == text.uppercased() else { return text }
        return text.split(separator: " ").map { word in
            let bare = word.trimmingCharacters(in: .punctuationCharacters)
            return acronyms.contains(bare) ? String(word) : capitalized(word)
        }.joined(separator: " ")
    }

    /// Enlève le motif, sauf s'il ne resterait plus de quoi reconnaître l'opération.
    private static func removing(_ pattern: String, from text: String) -> String {
        let result = text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        return result.filter(\.isLetter).count >= 2 ? result : text
    }

    private static func capitalized(_ word: Substring) -> String {
        var isFirst = true
        return String(word.map { character -> Character in
            guard character.isLetter else {
                if character == "-" || character == "'" || character == "(" { isFirst = true }
                return character
            }
            defer { isFirst = false }
            return isFirst ? character : Character(character.lowercased())
        })
    }
}

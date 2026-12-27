import Foundation

/// Pré-classement des transactions à partir du libellé (marchand, raw_wording, etc.).
enum TransactionClassifier {

    /// Catégories dépenses avec mots-clés (un match suffit, insensible à la casse).
    private static let expenseKeywords: [(category: String, keywords: [String])] = [
        ("Boucher", [
            "boucher", "boucherie", "boucheries", "viande", "charcut", "charcuterie", "traiteur viande"
        ]),
        ("Primeur", [
            "primeur", "primeurs", "fruits et legumes", "fruits et légumes", "maraicher", "marché", "marche couvert"
        ]),
        ("Fromager", [
            "fromager", "fromagerie", "fromages", "cremerie", "crèmerie", "laitier"
        ]),
        ("Poissonnier", [
            "poissonnier", "poissonnerie", "poissons", "maree", "marée", "crustace", "crustacé"
        ]),
        ("Alimentation", [
            "carrefour", "lidl", "auchan", "leclerc", "monoprix", "casino", "super u", "intermarche",
            "boulanger", "boulangerie", "marche", "epicerie", "biocoop", "naturalia", "picard",
            "franprix", "spar", "netto", "aldi", "grand frais", "food"
        ]),
        ("Restaurants", [
            "restaurant", "mcdo", "mcdonald", "kfc", "quick", "subway", "pizza", "sushi", "cafe", "café",
            "starbucks", "brasserie", "resto", "deliveroo", "ubereats", "uber eats", "just eat", "doordash",
            "burger", "brunch", "bistrot", "creperie", "crêperie"
        ]),
        ("Transport", [
            "essence", "carburant", "total ", "total energies", "shell", "bp ", "station ", "sncf",
            "ratp", "rer", "metro", "bus ", "uber", "bolt", "blablacar", "parking", "peage", "péage",
            "vignette", "autoroute", "citroen", "renault", "garage", "lavage", "carburant"
        ]),
        ("Logement", [
            "loyer", "rent", "edf", "engie", "gaz ", "electricite", "électricité", "eau ", "assurance habitation",
            "taxe habitation", "charges ", "copropriete", "agence immobiliere", "seloger"
        ]),
        ("Santé", [
            "pharmacie", "mutuelle", "medecin", "médecin", "hopital", "hôpital", "labo", "optique", "optic ",
            "dentaire", "dentiste", "kiné", "kine", "ameli", "cpam", "doctolib"
        ]),
        ("Loisirs", [
            "cinema", "cinéma", "netflix", "spotify", "steam", "playstation", "xbox", "nintendo",
            "concert", "sport", "fitness", "salle ", "theatre", "théâtre", "musee", "jeu ", "jeux "
        ]),
        ("Shopping", [
            "amazon", "cdiscount", "fnac", "ikea", "leroy", "decathlon", "zara", "hm ", "h&m",
            "galeries", "printemps", "la redoute", "vente-privee", "aliexpress", "ebay", "leboncoin"
        ]),
        ("Abonnements", [
            "abonnement", "orange", "sfr", "bouygues", "free ", "box ", "internet", "mobile ",
            "disney", "canal+", "canal +", "youtube premium", "apple music", "icloud", "dropbox"
        ]),
        ("Voyages", [
            "hotel", "hôtel", "airbnb", "booking", "expedia", "air france", "vueling", "ryanair",
            "easyjet", "volotea", "transavia", "train ", "tgv", "ouigo", "voyage ", "vacances"
        ]),
        ("Épargne", [
            "virement epargne", "assurance vie", "placement", "epargne", "épargne"
        ]),
        ("Livret", [
            "livret", "ldd", "virement livret", "versement livret"
        ]),
        ("PEA", [
            "pea ", "bourse", "virement pea"
        ])
    ]

    /// Revenus : mots-clés → rawValue IncomeSource.
    private static let incomeKeywords: [(source: String, keywords: [String])] = [
        ("refund", ["remboursement", "rembours ", "refund", "reversement", "trop percu"]),
        ("freelance", ["freelance", "facture", "honoraires", "mission", "auto-entrepreneur", "portage"])
    ]

    /// Suggère une catégorie de dépense à partir du libellé (wording + raw_wording).
    /// Retourne le nom de la catégorie ou "Autres" si aucun match.
    static func suggestExpenseCategoryName(wording: String, rawWording: String? = nil) -> String {
        let text = normalize(wording + " " + (rawWording ?? ""))
        for pair in expenseKeywords {
            if pair.keywords.contains(where: { text.contains($0) }) {
                return pair.category
            }
        }
        return "Autres"
    }

    /// Suggère une source de revenu à partir du libellé (retourne nil → garder « Autres revenus »).
    static func suggestIncomeSource(label: String) -> IncomeSource? {
        if SalaryDetection.looksLikeSalary(label: label) { return .salary }
        
        let text = normalize(label)
        for pair in incomeKeywords {
            if pair.keywords.contains(where: { text.contains($0) }) {
                return IncomeSource(rawValue: pair.source)
            }
        }
        return nil
    }

    private static func normalize(_ s: String) -> String {
        LabelNormalizer.normalizedForKeywordMatch(s)
    }
}

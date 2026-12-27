import SwiftUI

// MARK: - Palette d'un thème

/// Couleurs construites une seule fois par thème : elles sont relues à chaque ligne affichée.
struct ThemePalette {
    let accent: Color
    let accentFill: Color
    let accentDark: Color
    let background: Color
    let cardBackground: Color
    let negativeStart: Color
    let negativeEnd: Color

    init(fill: UInt32, fillDark: UInt32, accentOnDark: UInt32,
         background: UInt32, backgroundDark: UInt32, cardDark: UInt32,
         negativeStart: UInt32, negativeEnd: UInt32) {
        accent = Self.adaptive(light: fill, dark: accentOnDark)
        accentFill = Color(Self.uiColor(fill))
        accentDark = Color(Self.uiColor(fillDark))
        self.background = Self.adaptive(light: background, dark: backgroundDark)
        cardBackground = Self.adaptive(light: 0xFFFFFF, dark: cardDark)
        self.negativeStart = Color(Self.uiColor(negativeStart))
        self.negativeEnd = Color(Self.uiColor(negativeEnd))
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        let lightColor = uiColor(light)
        let darkColor = uiColor(dark)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? darkColor : lightColor })
    }

    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - Thèmes de couleur d'accentuation

enum AccentTheme: String, CaseIterable, Identifiable {
    case foret
    case lagon
    case minuit
    case iris
    case pivoine
    case bordeaux
    case braise
    case encre

    var id: String { rawValue }

    /// Thème enregistré → thème affiché. Ardoise a été remplacé par Encre (décembre 2026).
    static func resolve(_ raw: String?) -> AccentTheme {
        if raw == "ardoise" { return .encre }
        return raw.flatMap(AccentTheme.init(rawValue:)) ?? .foret
    }

    var label: String {
        switch self {
        case .foret: return "Forêt"
        case .lagon: return "Lagon"
        case .minuit: return "Minuit"
        case .iris: return "Iris"
        case .pivoine: return "Pivoine"
        case .bordeaux: return "Bordeaux"
        case .braise: return "Braise"
        case .encre: return "Encre"
        }
    }

    // MARK: - Couleurs

    private static let palettes: [AccentTheme: ThemePalette] =
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makePalette()) })

    private var palette: ThemePalette { Self.palettes[self] ?? makePalette() }

    /// Textes, icônes et courbes : éclairci en mode sombre pour rester lisible.
    var accent: Color { palette.accent }
    /// Fonds colorés portant du texte blanc (boutons, cartes) : identique en clair et en sombre.
    var accentFill: Color { palette.accentFill }
    /// Fin des dégradés de fond.
    var accentDark: Color { palette.accentDark }
    /// Affichage en courbe : fond gris clair et cartes blanches, les mêmes pour tous les thèmes.
    var background: Color { CurveDesign.isActive ? CurvePalette.background : palette.background }
    var cardBackground: Color { CurveDesign.isActive ? CurvePalette.card : palette.cardBackground }

    /// Argent reçu. Encre étant presque noir, les revenus y seraient confondus avec les dépenses : vert.
    var income: Color { self == .encre ? Self.neutralIncome : accent }
    private static let neutralIncome = ThemePalette.adaptive(light: 0x2A7A57, dark: 0x6FCF9F)

    private func makePalette() -> ThemePalette {
        switch self {
        case .foret:
            return ThemePalette(fill: 0x2D6A4F, fillDark: 0x1B4332, accentOnDark: 0x96B4A7,
                                background: 0xF5F7F5, backgroundDark: 0x0D1310, cardDark: 0x141E1A,
                                negativeStart: 0xB32E26, negativeEnd: 0x8A2420)
        case .lagon:
            return ThemePalette(fill: 0x0E7480, fillDark: 0x0A4650, accentOnDark: 0x86BAC0,
                                background: 0xF3F7F7, backgroundDark: 0x0B1314, cardDark: 0x141F21,
                                negativeStart: 0xB83232, negativeEnd: 0x8C1A1A)
        case .minuit:
            return ThemePalette(fill: 0x2D3A8C, fillDark: 0x1A235E, accentOnDark: 0x969CC6,
                                background: 0xF4F5FA, backgroundDark: 0x0A0C14, cardDark: 0x131624,
                                negativeStart: 0xC23352, negativeEnd: 0x961040)
        case .iris:
            return ThemePalette(fill: 0x5B4BC4, fillDark: 0x35298A, accentOnDark: 0xADA5E2,
                                background: 0xF6F5FB, backgroundDark: 0x0F0D18, cardDark: 0x1A1727,
                                negativeStart: 0xC23352, negativeEnd: 0x961040)
        case .pivoine:
            return ThemePalette(fill: 0xC63E6B, fillDark: 0x96264D, accentOnDark: 0xE29EB5,
                                background: 0xFCF6F8, backgroundDark: 0x1F1217, cardDark: 0x2B1B21,
                                negativeStart: 0xD1382E, negativeEnd: 0x8C1818)
        case .bordeaux:
            return ThemePalette(fill: 0x7B2D3A, fillDark: 0x4C1820, accentOnDark: 0xBD969C,
                                background: 0xFAF6F6, backgroundDark: 0x13090A, cardDark: 0x1E1213,
                                negativeStart: 0xC4603A, negativeEnd: 0x9E4020)
        case .braise:
            return ThemePalette(fill: 0xC75824, fillDark: 0x903911, accentOnDark: 0xE3AC92,
                                background: 0xFBF7F4, backgroundDark: 0x1C1510, cardDark: 0x291F18,
                                negativeStart: 0xCC2E24, negativeEnd: 0x841212)
        case .encre:
            return ThemePalette(fill: 0x33323A, fillDark: 0x151418, accentOnDark: 0xD6D6DB,
                                background: 0xF5F5F6, backgroundDark: 0x0C0C0D, cardDark: 0x1A1A1C,
                                negativeStart: 0xB83232, negativeEnd: 0x8C1A1A)
        }
    }

    // MARK: - Dégradé solde négatif (ton rouge harmonisé au thème)

    var negativeStart: Color { palette.negativeStart }
    var negativeEnd: Color { palette.negativeEnd }

    var negativeGradient: LinearGradient {
        LinearGradient(colors: [negativeStart, negativeEnd],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Palette de couleurs des catégories
    //
    // Palette matte universelle (8 couleurs) — cohérente sur tous les thèmes.
    // Les catégories spéciales (Épargne, Livret, PEA) conservent l'accent du thème
    // pour signaler visuellement leur nature distincte.
    // Les autres catégories utilisent la palette `CategoryPalette` définie dans AppDesign.swift.
    // Les clés sont les noms exacts des catégories par défaut.

    /// Construite une fois par thème : lue pour l'icône de chaque ligne affichée.
    private static let categoryColorsByTheme: [AccentTheme: [String: Color]] =
        Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.makeCategoryColors()) })

    var categoryColors: [String: Color] { Self.categoryColorsByTheme[self] ?? [:] }

    private func makeCategoryColors() -> [String: Color] {
        // Surcharges thème uniquement pour Épargne/Livret/PEA (accent du thème)
        // + Animaux et Abonnements qui n'ont pas d'entrée dans CategoryPalette.
        let base: [String: Color] = [
            // Palette matte universelle
            "Alimentation": CategoryPalette.alimentation,
            "Courses":       CategoryPalette.alimentation,
            "Primeur":       CategoryPalette.alimentation,
            "Nourriture":    CategoryPalette.alimentation,
            "Transport":     CategoryPalette.transport,
            "Logement":      CategoryPalette.logement,
            "Loyer":         CategoryPalette.logement,
            "Santé":         CategoryPalette.sante,
            "Médecin":       CategoryPalette.sante,
            "Pharmacie":     CategoryPalette.sante,
            "Loisirs":       CategoryPalette.loisirs,
            "Restaurants":   CategoryPalette.loisirs,
            "Shopping":      CategoryPalette.shopping,
            "Vêtements":     CategoryPalette.shopping,
            "Voyages":       CategoryPalette.voyages,
            "Vacances":      CategoryPalette.voyages,
            // Catégories sans entrée dédiée → gris neutre
            "Animaux":       CategoryPalette.autres,
            "Abonnements":   CategoryPalette.autres,
            "Autres":        CategoryPalette.autres,
            // Catégories spéciales — accent thème (distinctif intentionnel)
            "Épargne":       accent,
            "Livret":        accent,
            "PEA":           accent,
        ]
        return base
    }
}

// MARK: - Store

enum ThemeStore {
    static let key = "selectedAccentTheme"

    static var current: AccentTheme {
        get {
            AccentTheme.resolve(UserDefaults.standard.string(forKey: key))
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }
}


import SwiftData
import SwiftUI

@Model
final class Account {
    var id: UUID
    var name: String
    var balance: Double
    var isSavings: Bool
    var sortOrder: Int
    var iconName: String
    /// Identifiant Finary (comptes courants synchronisés via Finary).
    var finaryAccountId: String?

    /// Si true, le compte apparaît dans « Mon épargne » sur l’accueil.
    var showInEpargneSection: Bool = false

    /// Couleur personnalisée de l’icône (hexadécimal, nil = couleur par défaut selon le type de compte).
    var colorHex: String?

    /// Si true, le compte n’apparaît plus dans l’accueil ni dans les totaux.
    var isHidden: Bool = false

    /// Date/heure de la dernière saisie manuelle du solde (comptes manuels type Livret A). Les virements datant d’avant cette date n’augmentent pas le solde.
    var manualBalanceAsOfDate: Date?

    /// Couleur effective du compte (personnalisée ou par défaut).
    var color: Color {
        if let hex = colorHex, !hex.isEmpty, let c = Color(hex: hex) { return c }
        // Defaults aligned with app palette:
        // – savings  → forest green (#40916C, close to AppDesign.accent)
        // – checking → steel blue   (#6B8AA3, same as banking icon in Settings)
        return isSavings
            ? (Color(hex: "#40916C") ?? Color(red: 0.176, green: 0.416, blue: 0.310))
            : (Color(hex: "#6B8AA3") ?? Color(red: 0.420, green: 0.541, blue: 0.639))
    }

    @Relationship(deleteRule: .cascade, inverse: \Transaction.account)
    var transactions: [Transaction] = []

    init(
        id: UUID = UUID(),
        name: String,
        balance: Double = 0,
        isSavings: Bool = false,
        sortOrder: Int = 0,
        iconName: String = "building.columns.fill",
        finaryAccountId: String? = nil,
        showInEpargneSection: Bool = false,
        colorHex: String? = nil,
        manualBalanceAsOfDate: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.balance = balance
        self.isSavings = isSavings
        self.sortOrder = sortOrder
        self.iconName = iconName
        self.finaryAccountId = finaryAccountId
        self.showInEpargneSection = showInEpargneSection
        self.colorHex = colorHex
        self.manualBalanceAsOfDate = manualBalanceAsOfDate
    }

    static func iconFor(name: String, isSavings: Bool) -> String {
        let lower = name.lowercased()
        if lower.contains("pea") || lower.contains("compte titres") || lower.contains("cto") {
            return "chart.line.uptrend.xyaxis"
        }
        if isSavings {
            if lower.contains("livret a") { return "book.closed.fill" }
            if lower.contains("ldd") { return "leaf.fill" }
            return "banknote.fill"
        }
        return "building.columns.fill"
    }

    /// Détecte si le nom du compte ressemble à un compte d’épargne (livret, LDD, etc.).
    static func isSavingsFromName(_ name: String) -> Bool {
        let lower = name.lowercased().folding(options: .diacriticInsensitive, locale: .current)
        return lower.contains("livret") || lower.contains("ldd") || lower.contains("epargne") || lower.contains("épargne") || lower.contains("pea") || lower.contains("assurance vie")
    }
}

import SwiftData
import SwiftUI

@Model
final class Category: Identifiable {
    var id: UUID
    var name: String
    var icon: String
    var colorHex: String
    var isDefault: Bool
    var sortOrder: Int
    /// Plafond mensuel (nil = pas de budget défini).
    var budgetAmount: Double?

    @Relationship(deleteRule: .nullify, inverse: \Transaction.category)
    var transactions: [Transaction] = []

    init(
        id: UUID = UUID(),
        name: String,
        icon: String,
        colorHex: String,
        isDefault: Bool = false,
        sortOrder: Int = 0,
        budgetAmount: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorHex = colorHex
        self.isDefault = isDefault
        self.sortOrder = sortOrder
        self.budgetAmount = budgetAmount
    }

    var color: Color {
        if isDefault, let themed = ThemeStore.current.categoryColors[name] {
            return themed
        }
        return Color(hex: colorHex) ?? Color(red: 0.176, green: 0.416, blue: 0.310)
    }

    /// Couleur d’affichage alignée sur le thème d’accent du **profil** (multi-profils / pager), pas seulement `ThemeStore.current`.
    func resolvedSwatchColor(accentTheme: AccentTheme) -> Color {
        if isDefault, let themed = accentTheme.categoryColors[name] {
            return themed
        }
        return Color(hex: colorHex) ?? accentTheme.accent
    }
}

// MARK: - Règle de catégorisation automatique
/// Si le libellé d'une transaction contient le mot-clé, on lui applique la catégorie choisie.
@Model
final class AutoCategorizationRule {
    var id: UUID
    /// Mot-clé à chercher dans le libellé (insensible à la casse).
    var keyword: String
    /// UUID de la catégorie à appliquer.
    var categoryId: UUID
    var isActive: Bool
    var sortOrder: Int

    init(id: UUID = UUID(), keyword: String, categoryId: UUID, isActive: Bool = true, sortOrder: Int = 0) {
        self.id = id
        self.keyword = keyword
        self.categoryId = categoryId
        self.isActive = isActive
        self.sortOrder = sortOrder
    }
    
    @MainActor
    @discardableResult
    static func applyRulesToAllTransactions(context: ModelContext, fetchLimit: Int = 8_000) -> Int {
        let activeRules = (try? context.fetch(FetchDescriptor<AutoCategorizationRule>()))?.filter { $0.isActive } ?? []
        guard !activeRules.isEmpty else { return 0 }
        
        let allCats = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let catById: [UUID: Category] = allCats.reduce(into: [:]) { $0[$1.id] = $1 }

        var txDescriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        txDescriptor.fetchLimit = fetchLimit
        let allTx = (try? context.fetch(txDescriptor)) ?? []
        let expenses = allTx.filter { $0.type == .expense && !$0.isHidden }

        var count = 0
        for tx in expenses {
            let wording = tx.displayTitle.lowercased()
            if let matchingRule = activeRules.first(where: { wording.contains($0.keyword.lowercased()) }),
               let cat = catById[matchingRule.categoryId] {
                if tx.category?.id != cat.id {
                    tx.category = cat
                    count += 1
                }
            }
        }
        if count > 0 {
            context.safeSave()
            NotificationCenter.default.post(name: Notification.Name("TransactionsDidChangeNotification"), object: nil)
        }
        return count
    }
}

// MARK: - Catégories prédéfinies
extension Category {
    static let defaults: [Category] = [
        Category(name: "Alimentation", icon: "cart.fill", colorHex: "#E07A5F", isDefault: true, sortOrder: 0),
        Category(name: "Restaurants", icon: "fork.knife", colorHex: "#C1846B", isDefault: true, sortOrder: 1),
        Category(name: "Transport", icon: "car.fill", colorHex: "#5B9A8B", isDefault: true, sortOrder: 2),
        Category(name: "Logement", icon: "house.fill", colorHex: "#6B8AA3", isDefault: true, sortOrder: 3),
        Category(name: "Santé", icon: "heart.fill", colorHex: "#81B29A", isDefault: true, sortOrder: 4),
        Category(name: "Loisirs", icon: "gamecontroller.fill", colorHex: "#D4A373", isDefault: true, sortOrder: 5),
        Category(name: "Shopping", icon: "bag.fill", colorHex: "#A78BBA", isDefault: true, sortOrder: 6),
        Category(name: "Abonnements", icon: "repeat.circle.fill", colorHex: "#7CAFA4", isDefault: true, sortOrder: 7),
        Category(name: "Voyages", icon: "airplane", colorHex: "#D4C27A", isDefault: true, sortOrder: 8),
        Category(name: "Enfants", icon: "figure.2.and.child.holdinghands", colorHex: "#C97B8B", isDefault: true, sortOrder: 9),
        Category(name: "Animaux", icon: "pawprint.fill", colorHex: "#6BB89A", isDefault: true, sortOrder: 10),
        Category(name: "Épargne", icon: "banknote.fill", colorHex: "#2D6A4F", isDefault: true, sortOrder: 11),
        Category(name: "Livret", icon: "banknote.fill", colorHex: "#2D6A4F", isDefault: true, sortOrder: 12),
        Category(name: "PEA", icon: "chart.line.uptrend.xyaxis", colorHex: "#2D6A4F", isDefault: true, sortOrder: 13),
        Category(name: "Vape", icon: "wind", colorHex: "#7C8BA3", isDefault: true, sortOrder: 14),
        Category(name: "Boucher", icon: "flame.fill", colorHex: "#C97B8B", isDefault: true, sortOrder: 14),
        Category(name: "Primeur", icon: "leaf.fill", colorHex: "#81B29A", isDefault: true, sortOrder: 15),
        Category(name: "Fromager", icon: "circle.hexagongrid.fill", colorHex: "#D4C27A", isDefault: true, sortOrder: 16),
        Category(name: "Poissonnier", icon: "fish.fill", colorHex: "#6B8AA3", isDefault: true, sortOrder: 17),
        Category(name: "Autres", icon: "ellipsis.circle.fill", colorHex: "#9CA3AF", isDefault: true, sortOrder: 18),
    ]
}

import Foundation
import SwiftData

@Model
final class ManualInvestmentAccount: Identifiable {
    var id: UUID
    var name: String
    var isHidden: Bool
    var createdAt: Date
    var updatedAt: Date

    var positions: [ManualInvestmentPosition] = []

    init(
        id: UUID = UUID(),
        name: String,
        isHidden: Bool = false,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.isHidden = isHidden
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Somme des montants investis (prix d'achat × quantité) sur ce compte.
    var totalInvested: Double {
        positions.reduce(0) { $0 + $1.costBasis }
    }
}

@Model
final class ManualInvestmentPosition: Identifiable {
    var id: UUID
    var symbol: String
    var name: String
    var quantity: Double
    var purchasePrice: Double
    var purchaseDate: Date
    var currencyCode: String

    /// Dernier prix connu via Yahoo Finance.
    var lastPrice: Double?
    /// Date de mise à jour du dernier prix.
    var lastPriceUpdatedAt: Date?

    var account: ManualInvestmentAccount?

    init(
        id: UUID = UUID(),
        symbol: String,
        name: String,
        quantity: Double,
        purchasePrice: Double,
        purchaseDate: Date,
        currencyCode: String = "EUR",
        account: ManualInvestmentAccount? = nil
    ) {
        self.id = id
        self.symbol = symbol
        self.name = name
        self.quantity = quantity
        self.purchasePrice = purchasePrice
        self.purchaseDate = purchaseDate
        self.currencyCode = currencyCode
        self.account = account
    }

    /// Montant investi sur cette ligne (sans valorisation temps réel).
    var costBasis: Double {
        quantity * purchasePrice
    }

    /// Valeur actuelle estimée (si un prix a été récupéré).
    var currentValue: Double? {
        guard let lastPrice else { return nil }
        return lastPrice * quantity
    }

    /// Plus-value latente (valeur actuelle − coût d'achat), si disponible.
    var unrealizedPnl: Double? {
        guard let currentValue else { return nil }
        return currentValue - costBasis
    }
}

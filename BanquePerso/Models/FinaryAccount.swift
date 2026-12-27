import Foundation
import SwiftData

/// Compte Finary importé via finary_uapi (voir https://github.com/lasconic/finary_uapi).
/// Permet d'afficher les comptes d'épargne Finary dans l'app sans exposer les identifiants.
@Model
final class FinaryAccount: Identifiable {
    var id: String
    var name: String
    var balance: Double
    var bankName: String?
    var accountType: String?
    var currencyCode: String
    var lastSyncedAt: Date
    /// Si true, le compte n'apparaît nulle part dans l'app (Bourse, épargne, accueil).
    var isHidden: Bool = false
    /// Plus-value latente globale du compte (renseignée par le détail API).
    var upnl: Double?
    /// Valeur d'achat totale du compte (renseignée par le détail API).
    var buyingValue: Double?

    init(
        id: String,
        name: String,
        balance: Double,
        bankName: String? = nil,
        accountType: String? = nil,
        currencyCode: String = "EUR",
        lastSyncedAt: Date = .now,
        isHidden: Bool = false
    ) {
        self.id = id
        self.name = name
        self.balance = balance
        self.bankName = bankName
        self.accountType = accountType
        self.currencyCode = currencyCode
        self.lastSyncedAt = lastSyncedAt
        self.isHidden = isHidden
    }

    var isSavings: Bool {
        (accountType?.lowercased()).map { $0.contains("saving") || $0.contains("épargne") } ?? false
    }

    /// Compte d'investissement (PEA, CTO, PEE, etc.) utilisé dans l'onglet Bourse.
    /// On exclut ici les comptes bancaires (checking / courant / épargne / livrets).
    var isInvestment: Bool {
        let t = (accountType ?? "").lowercased()
        let n = name.lowercased()
        let bankLower = (bankName ?? "").lowercased()

        // D'abord : détection positive explicite des comptes d'investissement (PEA, CTO, PEE, PER, Epsor…)
        if t.contains("pea") || t.contains("plan d'épargne en actions") { return true }
        if t.contains("cto") || t.contains("compte titres") { return true }
        if t.contains("pee") || t == "per" || t.contains("pereco") || t.contains("plan d'épargne") { return true }
        if n.contains("pea") || n.contains("cto") { return true }
        if bankLower.contains("epsor") { return true }

        // Comptes bancaires / livrets → pas de bourse
        if t.contains("saving") || t.contains("épargne") || t.contains("epargne") { return false }
        if t.contains("checking") || t.contains("current") || t.contains("compte courant") { return false }
        if t.contains("cash") || t.contains("bank") { return false }
        if n.contains("livret") || n.contains("ldd") || n.contains("epargne") || n.contains("épargne") { return false }

        // Si compte bancaire (bankName non vide) sans upnl / buyingValue, on considère que ce n'est pas un compte bourse.
        if let bank = bankName, !bank.isEmpty, upnl == nil, buyingValue == nil {
            return false
        }

        return true
    }

    var displaySubtitle: String? {
        if let bank = bankName, !bank.isEmpty {
            return bank
        }
        return accountType
    }
}

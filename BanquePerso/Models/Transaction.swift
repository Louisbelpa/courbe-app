import SwiftData
import Foundation

@Model
final class TransactionSplit: Identifiable {
    var id: UUID
    var amount: Double

    @Relationship
    var category: Category?

    @Relationship
    var transaction: Transaction?

    init(
        id: UUID = UUID(),
        amount: Double,
        category: Category? = nil,
        transaction: Transaction? = nil
    ) {
        self.id = id
        self.amount = amount
        self.category = category
        self.transaction = transaction
    }
}

enum TransactionType: String, Codable, CaseIterable, Sendable {
    case expense = "expense"
    case income = "income"

    var label: String {
        switch self {
        case .expense: return "Dépense"
        case .income: return "Revenu"
        }
    }
}

enum RecurrenceFrequency: String, Codable, CaseIterable, Sendable {
    case weekly = "weekly"
    case monthly = "monthly"
    case quarterly = "quarterly"
    case yearly = "yearly"

    var label: String {
        switch self {
        case .weekly: return "Hebdomadaire"
        case .monthly: return "Mensuel"
        case .quarterly: return "Trimestriel"
        case .yearly: return "Annuel"
        }
    }

    var icon: String {
        switch self {
        case .weekly: return "calendar.badge.clock"
        case .monthly: return "repeat.circle.fill"
        case .quarterly: return "repeat.1.circle.fill"
        case .yearly: return "repeat.circle"
        }
    }
}

enum IncomeSource: String, Codable, CaseIterable, Sendable {
    case salary = "salary"
    case freelance = "freelance"
    case refund = "refund"
    case other = "other"

    var label: String {
        switch self {
        case .salary: return "Salaire"
        case .freelance: return "Freelance / Ponctuel"
        case .refund: return "Remboursement"
        case .other: return "Autres revenus"
        }
    }

    var icon: String {
        switch self {
        case .salary: return "briefcase.fill"
        case .freelance: return "laptopcomputer"
        case .refund: return "arrow.uturn.left.circle.fill"
        case .other: return "plus.circle.fill"
        }
    }
}

@Model
final class Transaction: Identifiable {
    #Index<Transaction>([\.date], [\.date, \.isHidden], [\.isRecurrent, \.isHidden], [\.finaryTransactionId], [\.bankTransactionStatus])

    var id: UUID
    var amount: Double
    var date: Date
    var note: String
    var type: TransactionType
    var incomeSource: IncomeSource?
    var merchant: String
    var isRecurrent: Bool
    var recurrenceFrequencyRaw: String?
    /// Diviseur pour l’équivalent mensuel (ex: 2 = on n’en a payé que la moitié). nil ou 1 = montant full.
    var recurrenceDivisor: Int?
    /// Identifiant de la transaction FinanceKit (Wallet) pour éviter les doublons à l’import.
    var financeKitTransactionId: String?
    /// Identifiant Finary (comptes courants) pour éviter les doublons à l'import.
    var finaryTransactionId: String?
    /// Si une dépense « virement vers Livret A » a été appliquée au solde d’un compte manuel, son id (évite double application).
    var creditedToManualAccountId: UUID?
    /// Si un revenu « virement depuis Livret A » (retrait vers compte courant) a été appliqué au solde d’un compte manuel, son id.
    var debitedFromManualAccountId: UUID?
    /// Statut renvoyé par la banque (ex. BOOK, OTHR, PDNG). « À venir » : souvent **PDNG** (ex. Boursorama) ou **OTHR** (ex. CIC), selon l’ASPSP.
    var bankTransactionStatus: String?
    /// Chaînes brutes renvoyées par Enable Banking (PSD2) — pour debug / comparaison avec l’app banque (souvent `value_date` = exécution prévue).
    var ebBookingDateRaw: String?
    var ebValueDateRaw: String?
    var ebTransactionDateRaw: String?
    var ebEntryReferenceRaw: String?
    var ebTransactionIdRaw: String?
    var ebReferenceNumber: String?
    /// Champ `note` de l’API EB (distinct du libellé `remittance_information` stocké dans `note`).
    var ebApiNote: String?
    /// Clés JSON présentes sur la ligne (dernier import EB) — diagnostic si dates/refs absentes.
    var ebResponseKeysSample: String?
    /// IBAN du bénéficiaire (creditor) pour les débits — utilisé pour « Bénéficiaires récents » dans les virements.
    var creditorIban: String?
    /// Si true, la transaction reste visible dans les listes mais n’est pas prise en compte dans les totaux (dépenses, revenus, soldes, graphiques).
    var isHidden: Bool = false

    @Relationship
    var category: Category?

    @Relationship
    var account: Account?

    @Relationship(deleteRule: .cascade, inverse: \TransactionSplit.transaction)
    var splitItems: [TransactionSplit] = []

    var recurrenceFrequency: RecurrenceFrequency? {
        get {
            guard let raw = recurrenceFrequencyRaw else { return nil }
            return RecurrenceFrequency(rawValue: raw)
        }
        set { recurrenceFrequencyRaw = newValue?.rawValue }
    }

    init(
        id: UUID = UUID(),
        amount: Double,
        date: Date = .now,
        note: String = "",
        type: TransactionType,
        incomeSource: IncomeSource? = nil,
        merchant: String = "",
        isRecurrent: Bool = false,
        recurrenceFrequency: RecurrenceFrequency? = nil,
        recurrenceDivisor: Int? = nil,
        account: Account? = nil,
        category: Category? = nil,
        financeKitTransactionId: String? = nil,
        finaryTransactionId: String? = nil,
        creditedToManualAccountId: UUID? = nil,
        debitedFromManualAccountId: UUID? = nil,
        bankTransactionStatus: String? = nil,
        creditorIban: String? = nil,
        isHidden: Bool = false,
        ebBookingDateRaw: String? = nil,
        ebValueDateRaw: String? = nil,
        ebTransactionDateRaw: String? = nil,
        ebEntryReferenceRaw: String? = nil,
        ebTransactionIdRaw: String? = nil,
        ebReferenceNumber: String? = nil,
        ebApiNote: String? = nil,
        ebResponseKeysSample: String? = nil,
        splitItems: [TransactionSplit] = []
    ) {
        self.id = id
        self.amount = amount
        self.date = date
        self.note = note
        self.type = type
        self.incomeSource = incomeSource
        self.merchant = merchant
        self.isRecurrent = isRecurrent
        self.recurrenceFrequencyRaw = recurrenceFrequency?.rawValue
        self.recurrenceDivisor = recurrenceDivisor
        self.account = account
        self.category = category
        self.financeKitTransactionId = financeKitTransactionId
        self.finaryTransactionId = finaryTransactionId
        self.creditedToManualAccountId = creditedToManualAccountId
        self.debitedFromManualAccountId = debitedFromManualAccountId
        self.bankTransactionStatus = bankTransactionStatus
        self.creditorIban = creditorIban
        self.isHidden = isHidden
        self.ebBookingDateRaw = ebBookingDateRaw
        self.ebValueDateRaw = ebValueDateRaw
        self.ebTransactionDateRaw = ebTransactionDateRaw
        self.ebEntryReferenceRaw = ebEntryReferenceRaw
        self.ebTransactionIdRaw = ebTransactionIdRaw
        self.ebReferenceNumber = ebReferenceNumber
        self.ebApiNote = ebApiNote
        self.ebResponseKeysSample = ebResponseKeysSample
        self.splitItems = splitItems
    }

    var displayTitle: String {
        // Boursorama / Enable Banking utilisent parfois "\" comme séparateur dans le merchant.
        // Pour l'affichage, on remplace par des espaces (ça n'impacte pas la logique de dédup/matching
        // qui s'appuie sur d'autres normalisations).
        let prettyMerchant = merchant.replacingOccurrences(of: "\\", with: " ")
        let prettyNote = note.replacingOccurrences(of: "\\", with: " ")
        if !prettyMerchant.isEmpty { return prettyMerchant }
        if !prettyNote.isEmpty { return prettyNote }
        if type == .income { return incomeSource?.label ?? "Revenu" }
        return category?.name ?? "Transaction"
    }

    /// Titre court pour les listes : uniquement le marchand (première partie avant « · »), pour éviter d’afficher le libellé complet.
    var listDisplayTitle: String {
        let rawWithNoBackslashes = (merchant.isEmpty ? note : merchant).replacingOccurrences(of: "\\", with: " ")
        guard !rawWithNoBackslashes.isEmpty else { return displayTitle }
        let parts = rawWithNoBackslashes
            .components(separatedBy: " · ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if parts.isEmpty { return rawWithNoBackslashes }
        if parts.count == 1 { return parts[0] }
        if let virPart = parts.first(where: { $0.range(of: "VIR de", options: .caseInsensitive) != nil }) {
            return virPart
        }
        if let longest = parts.max(by: { $0.count < $1.count }) {
            return longest
        }
        return parts[0]
    }

    // MARK: - Statut banque (PSD2 / Enable Banking)

    /// Opération non encore comptabilisée (hors agrégats « période passée », graphiques, etc.).
    var isPendingBankBooking: Bool {
        let s = (bankTransactionStatus ?? "").uppercased()
        return s == "PDNG" || s == "OTHR"
    }

    /// Libellé type virement « VIR … » — exclu de « Transactions à venir » même lorsque le statut est PDNG.
    var isVirBankTransferLabel: Bool {
        "\(note) \(merchant)".uppercased().contains("VIR")
    }

    /// Libellé technique provisoire (ex. Boursorama) qui ne doit pas être affiché en "à venir".
    /// Cas observé: "Transfert de fond en cours" / "Transfert de fonds en cours".
    var isTechnicalPendingTransferLabel: Bool {
        guard isPendingBankBooking else { return false }
        let text = "\(note) \(merchant)"
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
        return text.contains("transfert de fond en cours")
            || text.contains("transfert de fonds en cours")
    }

    /// True si cette transaction doit être comptée dans les totaux « revenus » (exclut les revenus des comptes d’épargne type Livret A).
    var countsAsIncomeInTotals: Bool {
        guard type == .income, !isHidden else { return false }
        if let acc = account, acc.isSavings { return false }
        return true
    }

    /// True s’il s’agit d’un retrait d’épargne vers le compte courant (retrait manuel ou virement
    /// depuis le livret dont le libellé contient le nom du titulaire configuré dans les réglages).
    var isSavingsWithdrawal: Bool { isSavingsWithdrawal(profileId: nil) }

    /// - Parameter profileId: profil des opérations (nil : profil affiché).
    func isSavingsWithdrawal(profileId: UUID?) -> Bool {
        guard type == .income && !isHidden else { return false }
        if debitedFromManualAccountId != nil { return true }
        let text = "\(merchant) \(note)".lowercased().folding(options: .diacriticInsensitive, locale: .current)
        return SavingsOwnerStore.isOwnerIncomingTransfer(text: text, profileId: profileId)
    }

    /// Remboursement récurrent (ex. mutuelle, participation employeur) : revenu « Remboursement » marqué récurrent.
    /// Vient en déduction des charges dans le « solde après charges » tant qu'il n'est pas encore reçu sur la période.
    var isRecurringRefund: Bool {
        type == .income && isRecurrent && incomeSource == .refund
    }

    /// Équivalent mensuel pour les dépenses récurrentes et les remboursements récurrents (utilisé pour charges et prévisions).
    /// Si recurrenceDivisor == 2, on compte seulement la moitié (charge partagée).
    var monthlyEquivalentAmount: Double {
        guard type == .expense || isRecurringRefund, isRecurrent, let freq = recurrenceFrequency else { return 0 }
        return Self.monthlyEquivalent(of: amount, frequency: freq, divisor: recurrenceDivisor)
    }

    /// Conversion d'un montant périodique en équivalent mensuel (divisor 2 = charge partagée).
    static func monthlyEquivalent(of amount: Double, frequency: RecurrenceFrequency, divisor: Int? = nil) -> Double {
        let base: Double
        switch frequency {
        case .weekly: base = amount * (52.0 / 12.0)
        case .monthly: base = amount
        case .quarterly: base = amount / 3.0
        case .yearly: base = amount / 12.0
        }
        return base / Double(divisor ?? 1)
    }

    /// Normalisation du libellé pour le regroupement des charges récurrentes (aligné avec ChargesView).
    /// Délègue à LabelNormalizer (centralisation).
    static func normalizeLabelForRecurring(_ s: String) -> String {
        LabelNormalizer.normalizedKeyForRecurring(s)
    }

    /// Clé d’affichage « récurrent » : (libellé normalisé, montant). Utilisée pour afficher l’icône récurrente
    /// sur toute transaction dont le libellé+montant correspondent à une charge récurrente enregistrée (isRecurrent).
    static func recurringDisplayKey(for transaction: Transaction) -> String {
        let rawJoined = [transaction.merchant, transaction.note]
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLabel = rawJoined.isEmpty ? transaction.displayTitle : rawJoined
        let normalized = normalizeLabelForRecurring(rawLabel)
        return "\(normalized)|\(transaction.amount)"
    }

    // MARK: - Détection récurrence (mots-clés)

    static let defaultForcedMonthlyRecurringKeywords: [String] = [
        "ligue 1",
        "netflix",
        "spotify",
        "revolut ligue 1"
    ]

    /// Mots-clés (insensibles à la casse / accents) forçant une récurrence mensuelle.
    /// Configurable via UserDefaults ; retombe sur les valeurs par défaut si vide.
    static var forcedMonthlyRecurringKeywords: [String] {
        if let custom = UserDefaults.standard.array(forKey: ProfileStore.defaultsKey("forcedMonthlyRecurringKeywords")) as? [String], !custom.isEmpty {
            return custom
        }
        return defaultForcedMonthlyRecurringKeywords
    }

    // Pre-compiled regex for keyword normalization (avoid recompiling per call)
    // Ne jamais utiliser `try!` ici : une erreur d'initialisation de regex pourrait faire crash à l'app.
    private static let nonAlphanumRegex: NSRegularExpression? = try? NSRegularExpression(pattern: "[^\\p{L}\\p{Nd}]+")
    private static let multiSpaceRegex: NSRegularExpression? = try? NSRegularExpression(pattern: "\\s+")

    private static let keywordTextMemo = LabelNormalizer.Memo()

    private static func normalizedForKeywords(_ joined: String) -> String {
        let folded = joined.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)

        // Normalisation robuste (fallback si regex non initialisées)
        let normalizedForKeywords: String
        if let nonAlphanumRegex = nonAlphanumRegex, let multiSpaceRegex = multiSpaceRegex {
            let range = NSRange(folded.startIndex..., in: folded)
            let cleaned = nonAlphanumRegex.stringByReplacingMatches(in: folded, range: range, withTemplate: " ")
            let cleanedRange = NSRange(cleaned.startIndex..., in: cleaned)
            normalizedForKeywords = multiSpaceRegex.stringByReplacingMatches(in: cleaned, range: cleanedRange, withTemplate: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            // Fallback simple : suppression des chiffres + remplacement par des espaces
            let noDigits = folded.replacingOccurrences(of: "\\d+", with: "", options: .regularExpression)
            let noSpecials = noDigits.replacingOccurrences(of: "[^\\p{L}\\p{Nd}]+", with: " ", options: .regularExpression)
            normalizedForKeywords = noSpecials
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return normalizedForKeywords
    }

    /// True si le libellé (merchant + note) ressemble à un abonnement connu.
    var looksLikeForcedMonthlyRecurring: Bool {
        // Appelé pour chaque ligne affichée : le texte normalisé est gardé en mémoire.
        let normalizedForKeywords = Self.keywordTextMemo.value(for: "\(merchant) \(note)", compute: Self.normalizedForKeywords)
        return Transaction.forcedMonthlyRecurringKeywords.contains { normalizedForKeywords.contains($0) }
    }

    /// Applique la règle "mots-clés" : force la transaction en récurrente mensuelle si applicable.
    /// Retourne true si la transaction a été modifiée.
    @discardableResult
    func applyForcedMonthlyRecurringIfNeeded() -> Bool {
        guard type == .expense, !isHidden else { return false }
        guard looksLikeForcedMonthlyRecurring else { return false }
        let changed = (!isRecurrent) || (recurrenceFrequencyRaw != RecurrenceFrequency.monthly.rawValue)
        isRecurrent = true
        recurrenceFrequencyRaw = RecurrenceFrequency.monthly.rawValue
        return changed
    }

    // MARK: - Détection Virements Livret A (Centralisé)

    /// Détecte si un libellé correspond à un virement VERS un livret d'épargne (LDD, Livret A, etc.).
    /// Utilisé pour l'appairage automatique entre compte courant et livret manuel.
    /// - Parameter profileId: profil des opérations, pour le nom du titulaire (nil : profil affiché).
    static func isTransferToLivret(text: String, profileId: UUID? = nil) -> Bool {
        let t = LabelNormalizer.foldAndLower(text)
        return t.contains("livret")
            || t.contains("ldd")
            || (t.contains("virement") && (t.contains("epargne") || t.contains("livret a") || t.contains(" l.a") || t.contains(" l'a") || t.contains(" vir la")))
            || (t.contains("versement") && (t.contains("epargne") || t.contains("livret")))
            || (t.contains("vir ") && (t.contains("epargne") || t.contains("livret")))
            // Nouveaux patterns CIC détectés
            || t.contains("contrat personnel ajustable")
            // Virement entrant depuis le livret du titulaire (nom configurable dans les réglages)
            || SavingsOwnerStore.isOwnerIncomingTransfer(text: text, profileId: profileId)
    }

    static func isLivretTransfer(text: String, profileId: UUID? = nil) -> Bool {
        isTransferToLivret(text: text, profileId: profileId) || isTransferFromLivret(text: text, profileId: profileId)
    }

    /// Détecte si un libellé correspond à un virement DEPUIS un livret d'épargne (retrait vers compte courant).
    static func isTransferFromLivret(text: String, profileId: UUID? = nil) -> Bool {
        let t = LabelNormalizer.foldAndLower(text)
        return t.contains("livret")
            || t.contains("ldd")
            || (t.contains("retrait") && (t.contains("epargne") || t.contains("livret")))
            || (t.contains("virement") && (t.contains("epargne") || t.contains("livret a") || t.contains(" l.a") || t.contains(" l'a") || t.contains(" vir la")))
            || (t.contains("vir ") && (t.contains("epargne") || t.contains("livret")))
            // Nouveaux patterns CIC détectés
            || t.contains("contrat personnel ajustable")
            // Virement entrant depuis le livret du titulaire (nom configurable dans les réglages)
            || SavingsOwnerStore.isOwnerIncomingTransfer(text: text, profileId: profileId)
    }
}

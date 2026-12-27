import Foundation

/// Logique partagée avec `ChargesView` : détection « charge déjà passée » sur la période salaire.
/// Le tableau de bord doit utiliser la même règle pour ne pas afficher un « solde après charges »
/// alors que l’écran Charges marque tout comme payé.
enum RecurringChargeMatching {

    /// Les mêmes libellés sont normalisés des milliers de fois par calcul : résultat mémorisé (NSCache = thread-safe).
    private static let normalizedLabelCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 10_000
        return cache
    }()

    /// Minuscules sans accents, chiffres supprimés, tout le reste ramené à une espace unique.
    static func normalizeLabel(_ s: String) -> String {
        let cacheKey = s as NSString
        if let cached = normalizedLabelCache.object(forKey: cacheKey) { return cached as String }

        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        var out = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            if scalar >= "a" && scalar <= "z" {
                if pendingSpace, !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(scalar)
            } else if scalar.properties.generalCategory != .decimalNumber {
                pendingSpace = true
            }
        }
        let result = String(out)
        normalizedLabelCache.setObject(result as NSString, forKey: cacheKey)
        return result
    }

    /// Coefficient de Dice sur les mots (longueur ≥ 3) de deux labels normalisés.
    /// Retourne 0.0–1.0 ; 1.0 = identiques, 0.0 = aucun mot commun.
    static func diceSimilarity(_ a: String, _ b: String) -> Double {
        let tokens: (String) -> Set<String> = { s in
            Set(s.split(separator: " ").map(String.init).filter { $0.count >= 3 })
        }
        let ta = tokens(a)
        let tb = tokens(b)
        guard !ta.isEmpty, !tb.isEmpty else { return 0 }
        let shared = ta.intersection(tb).count
        return Double(2 * shared) / Double(ta.count + tb.count)
    }

    /// Libellé normalisé pour le regroupement des récurrentes (aligné ChargesView).
    static func recurringNormalizedLabel(for transaction: Transaction) -> String {
        let rawLabel = transaction.merchant.isEmpty ? transaction.displayTitle : transaction.merchant
        return normalizeLabel(rawLabel)
    }

    /// Libellé pour la détection « déjà passée » : merchant + note (aligné ChargesView).
    static func matchingLabel(for transaction: Transaction) -> String {
        let raw = [transaction.merchant, transaction.note]
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let source = raw.isEmpty ? (transaction.merchant.isEmpty ? transaction.note : transaction.merchant) : raw
        return normalizeLabel(source.isEmpty ? "Sans libellé" : source)
    }

    /// - Parameter profileId: profil des réglages « montant variable » (nil = profil actif).
    static func recurringGroupingKey(for transaction: Transaction, profileId: UUID? = nil) -> String {
        let normalizedLabel = recurringNormalizedLabel(for: transaction)
        // Remboursement à montant variable : une seule série par émetteur, quel que soit le montant.
        if VariableRefundStore.isVariable(transaction, profileId: profileId) {
            return "\(normalizedLabel)|variable|\(transaction.recurrenceFrequencyRaw ?? "")"
        }
        return "\(normalizedLabel)|\(transaction.amount)|\(transaction.recurrenceFrequencyRaw ?? "")"
    }

    /// Même règle de rapprochement de libellés que `paidRepresentativeIds`.
    static func labelsMatch(_ groupLabel: String, _ otherLabel: String) -> Bool {
        groupLabel == otherLabel
            || (groupLabel.count >= 3 && otherLabel.contains(groupLabel))
            || (otherLabel.count >= 3 && groupLabel.contains(otherLabel))
            || diceSimilarity(groupLabel, otherLabel) >= 0.5
    }

    /// Part minimale du montant habituel pour qu'un virement compte comme « le » remboursement variable du mois
    /// (évite qu'un petit virement ponctuel du même émetteur le marque comme reçu).
    static let variableRefundMinimumShare = 0.5

    /// Montant attendu d'un remboursement à montant variable : moyenne des 3 derniers virements reçus
    /// du même émetteur (au moins la moitié du dernier montant marqué récurrent), sinon ce dernier montant.
    static func variableRefundExpectedAmount(series: [Transaction], incomeHistory: [Transaction]) -> Double {
        guard let anchor = series.max(by: { $0.date < $1.date }) else { return 0 }
        let groupLabel = matchingLabel(for: anchor)
        let minimum = anchor.amount * variableRefundMinimumShare
        var seen = Set<UUID>()
        let received = (series + incomeHistory)
            .filter { tx in
                tx.type == .income && !tx.isHidden && !tx.isPendingBankBooking
                    && tx.amount >= minimum
                    && labelsMatch(groupLabel, matchingLabel(for: tx))
                    && seen.insert(tx.id).inserted
            }
            .sorted { $0.date > $1.date }
            .prefix(3)
        guard !received.isEmpty else { return anchor.amount }
        return received.reduce(0) { $0 + $1.amount } / Double(received.count)
    }

    /// Identifiants représentatifs (premier de chaque groupe) des séries considérées comme déjà payées sur la période.
    /// Série de remboursements récurrents (une par émetteur + montant, ou par émetteur si montant variable).
    struct RefundSeries {
        let key: String
        /// Premier de la série : sert d'identifiant (coches manuelles, détail).
        let representative: Transaction
        let isVariableAmount: Bool
        /// Montant attendu par occurrence (estimé si variable).
        let expectedAmount: Double
        let monthlyEquivalent: Double
    }

    /// Regroupe les remboursements récurrents et estime le montant attendu des séries à montant variable.
    /// - Parameter incomeHistory: revenus récents (plusieurs mois) servant à la moyenne des montants variables.
    static func refundSeries(
        recurringRefunds: [Transaction],
        incomeHistory: [Transaction],
        profileId: UUID? = nil
    ) -> [RefundSeries] {
        let grouped = Dictionary(grouping: recurringRefunds) { recurringGroupingKey(for: $0, profileId: profileId) }
        return grouped.compactMap { key, txs -> RefundSeries? in
            guard let first = txs.first, let freq = first.recurrenceFrequency else { return nil }
            let isVariable = VariableRefundStore.isVariable(first, profileId: profileId)
            let expected = isVariable
                ? variableRefundExpectedAmount(series: txs, incomeHistory: incomeHistory)
                : first.amount
            let monthly = isVariable
                ? Transaction.monthlyEquivalent(of: expected, frequency: freq, divisor: first.recurrenceDivisor)
                : first.monthlyEquivalentAmount
            return RefundSeries(
                key: key,
                representative: first,
                isVariableAmount: isVariable,
                expectedAmount: expected,
                monthlyEquivalent: monthly
            )
        }
    }

    /// Références de montant pour `paidRepresentativeIds` (séries à montant variable uniquement).
    static func variableAmountReferences(for series: [RefundSeries]) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: series.filter(\.isVariableAmount).map { ($0.key, $0.expectedAmount) })
    }

    /// - Parameter variableAmountReferences: montant attendu par clé de série (`recurringGroupingKey`) pour les
    ///   remboursements à montant variable : le rapprochement se fait alors sur le libellé et un montant
    ///   ≥ `variableRefundMinimumShare` × attendu, au lieu de ±2 %.
    static func paidRepresentativeIds(
        recurringExpenses: [Transaction],
        paidCandidates: [Transaction],
        variableAmountReferences: [String: Double] = [:],
        profileId: UUID? = nil
    ) -> Set<UUID> {
        let groupedRecurring = Dictionary(grouping: recurringExpenses) { recurringGroupingKey(for: $0, profileId: profileId) }
        let ids = groupedRecurring.compactMap { (key, txs) -> UUID? in
            guard let first = txs.first else { return nil }

            let groupLabel = matchingLabel(for: first)
            if let expected = variableAmountReferences[key] {
                let minimum = expected * variableRefundMinimumShare
                let hasMatch = paidCandidates.contains { paid in
                    paid.amount > 0 && paid.amount >= minimum && labelsMatch(groupLabel, matchingLabel(for: paid))
                }
                return hasMatch ? first.id : nil
            }
            let referenceAmounts: [Double] = txs.flatMap { tx in
                let full = tx.amount
                let divisor = Double(tx.recurrenceDivisor ?? 1)
                if divisor > 1 {
                    return [full, full / divisor]
                } else {
                    return [full]
                }
            }

            let hasMatch = paidCandidates.contains { paid in
                guard paid.amount != 0 else { return false }
                // Montant d'abord (comparaison quasi gratuite), libellé seulement si le montant colle.
                let amountMatches = referenceAmounts.contains { ref in
                    let diff = abs(paid.amount - ref)
                    let threshold = max(abs(ref) * 0.02, 0.01)
                    return diff <= threshold
                }
                return amountMatches && labelsMatch(groupLabel, matchingLabel(for: paid))
            }

            return hasMatch ? first.id : nil
        }
        return Set(ids)
    }

    /// Un seul virement qui rembourse plusieurs séries du même émetteur d'un coup (ex. 121 € + 60 € → 181 €) :
    /// retourne les représentants des séries pas encore reçues dont la somme des montants attendus
    /// vaut le montant d'un virement au libellé compatible (±2 %). Plus petite combinaison de 2 séries ou plus.
    static func combinedReceivedRepresentativeIds(
        series: [RefundSeries],
        alreadyReceived: Set<UUID>,
        candidates: [Transaction]
    ) -> Set<UUID> {
        let open = series.filter { !alreadyReceived.contains($0.representative.id) && $0.expectedAmount > 0 }
        guard open.count >= 2 else { return [] }
        var result = Set<UUID>()
        for paid in candidates where paid.amount > 0 {
            let paidLabel = matchingLabel(for: paid)
            let sameIssuer = open.filter {
                !result.contains($0.representative.id)
                    && labelsMatch(matchingLabel(for: $0.representative), paidLabel)
            }
            // Au-delà, la recherche exhaustive devient coûteuse ; cas irréaliste pour un même émetteur.
            guard sameIssuer.count >= 2, sameIssuer.count <= 8 else { continue }
            var best: [RefundSeries]?
            for mask in 1..<(1 << sameIssuer.count) where mask.nonzeroBitCount >= 2 {
                let subset = sameIssuer.indices.filter { mask & (1 << $0) != 0 }.map { sameIssuer[$0] }
                let sum = subset.reduce(0) { $0 + $1.expectedAmount }
                guard abs(paid.amount - sum) <= max(sum * 0.02, 0.01) else { continue }
                if best == nil || subset.count < best!.count { best = subset }
            }
            best?.forEach { result.insert($0.representative.id) }
        }
        return result
    }
}

/// Remboursements récurrents dont le montant varie d'un mois à l'autre (ex. part de loyer + dépenses partagées).
/// Stocké par libellé normalisé de l'émetteur (stable d'un mois à l'autre) dans UserDefaults scopé profil :
/// pas de propriété `@Model` → pas de migration.
enum VariableRefundStore {
    /// Profil actif par défaut ; les calculs d'accueil passent leur propre profil (toutes les pages vivent en même temps).
    private static func storageKey(_ profileId: UUID?) -> String {
        ProfileStore.defaultsKey("variableAmountRefundLabels", optionalProfileId: profileId)
    }

    static func labels(profileId: UUID? = nil) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: storageKey(profileId)) ?? [])
    }

    static func isVariable(_ transaction: Transaction, profileId: UUID? = nil) -> Bool {
        guard transaction.isRecurringRefund else { return false }
        return labels(profileId: profileId).contains(RecurringChargeMatching.recurringNormalizedLabel(for: transaction))
    }

    static func setVariable(_ isVariable: Bool, for transaction: Transaction, profileId: UUID? = nil) {
        let label = RecurringChargeMatching.recurringNormalizedLabel(for: transaction)
        guard !label.isEmpty else { return }
        var current = labels(profileId: profileId)
        if isVariable { current.insert(label) } else { current.remove(label) }
        UserDefaults.standard.set(Array(current).sorted(), forKey: storageKey(profileId))
    }
}

/// Date de dernière échéance d'une série récurrente (charge ou remboursement) : au-delà, la série
/// ne compte plus dans les charges, les remboursements ni le solde après charges.
/// Clé = libellé normalisé + fréquence (indépendante du montant et de l'option « montant variable »).
enum RecurrenceEndStore {
    private static func storageKey(_ profileId: UUID?) -> String {
        ProfileStore.defaultsKey("recurrenceEndDates", optionalProfileId: profileId)
    }

    private static func seriesKey(for transaction: Transaction) -> String {
        "\(RecurringChargeMatching.recurringNormalizedLabel(for: transaction))|\(transaction.recurrenceFrequencyRaw ?? "")"
    }

    private static func allEndDates(profileId: UUID?) -> [String: Double] {
        (UserDefaults.standard.dictionary(forKey: storageKey(profileId)) as? [String: Double]) ?? [:]
    }

    static func endDate(for transaction: Transaction, profileId: UUID? = nil) -> Date? {
        let all = allEndDates(profileId: profileId)
        guard !all.isEmpty else { return nil }
        return all[seriesKey(for: transaction)].map { Date(timeIntervalSince1970: $0) }
    }

    static func setEndDate(_ date: Date?, for transaction: Transaction, profileId: UUID? = nil) {
        var current = allEndDates(profileId: profileId)
        current[seriesKey(for: transaction)] = date.map { Calendar.current.startOfDay(for: $0).timeIntervalSince1970 }
        UserDefaults.standard.set(current, forKey: storageKey(profileId))
    }

    /// Série terminée pour la période commençant à `periodStart` (dernière échéance avant le début de période).
    static func isEnded(_ transaction: Transaction, periodStart: Date, profileId: UUID? = nil) -> Bool {
        guard let end = endDate(for: transaction, profileId: profileId) else { return false }
        return end < Calendar.current.startOfDay(for: periodStart)
    }
}

/// Remboursement récurrent saisi à l'avance (aucune transaction reçue encore) : affiché en « attendu »
/// et rapproché des revenus par libellé, sans jamais compter dans les revenus ni le solde.
/// Stocké dans les préférences du profil (inclus dans le backup), pas en SwiftData,
/// pour ne pas devoir l'exclure de toutes les requêtes `Transaction`.
struct PlannedRefund: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var label: String
    var amount: Double
    var frequency: RecurrenceFrequency
    /// Attendu une seule fois : disparaît la période suivant sa réception (`frequency` ignorée).
    var isOneShot: Bool = false
    /// Dernière échéance (remboursements récurrents limités dans le temps).
    var endDate: Date?
    var createdAt: Date = Date()
}

enum PlannedRefundStore {
    private static func storageKey(_ profileId: UUID?) -> String {
        ProfileStore.defaultsKey("plannedRefunds", optionalProfileId: profileId)
    }

    static func all(profileId: UUID? = nil) -> [PlannedRefund] {
        guard let data = UserDefaults.standard.data(forKey: storageKey(profileId)) else { return [] }
        do {
            return try JSONDecoder().decode([PlannedRefund].self, from: data)
        } catch {
            AppLogger.data.error("PlannedRefundStore: décodage impossible — \(error.localizedDescription)")
            return []
        }
    }

    static func contains(id: UUID) -> Bool {
        all().contains { $0.id == id }
    }

    static func save(_ refund: PlannedRefund, profileId: UUID? = nil) {
        var current = all(profileId: profileId)
        if let index = current.firstIndex(where: { $0.id == refund.id }) {
            current[index] = refund
        } else {
            current.append(refund)
        }
        write(current, profileId: profileId)
    }

    static func remove(id: UUID, profileId: UUID? = nil) {
        write(all(profileId: profileId).filter { $0.id != id }, profileId: profileId)
    }

    private static func write(_ refunds: [PlannedRefund], profileId: UUID?) {
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(refunds), forKey: storageKey(profileId))
        } catch {
            AppLogger.data.error("PlannedRefundStore: encodage impossible — \(error.localizedDescription)")
        }
    }

    /// Transactions non insérées représentant les remboursements prévus actifs sur la période,
    /// à ajouter aux remboursements récurrents.
    /// - Un prévu dont la dernière échéance précède la période est ignoré.
    /// - Un prévu « une seule fois » déjà reçu avant la période (revenu correspondant dans `incomeHistory`,
    ///   daté après sa saisie) est supprimé du store ; reçu pendant la période, il apparaît comme « reçu ».
    static func transientRefunds(
        periodStart: Date,
        incomeHistory: [Transaction],
        profileId: UUID? = nil
    ) -> [Transaction] {
        let periodStartDay = Calendar.current.startOfDay(for: periodStart)
        return all(profileId: profileId).compactMap { planned -> Transaction? in
            let label = RecurringChargeMatching.normalizeLabel(planned.label)
            guard !label.isEmpty, planned.amount > 0 else { return nil }
            if !planned.isOneShot, let end = planned.endDate, end < periodStartDay { return nil }
            let transient = Transaction(
                id: planned.id,
                amount: planned.amount,
                date: .distantPast,
                type: .income,
                incomeSource: .refund,
                merchant: planned.label,
                isRecurrent: true,
                // Une seule fois : compté pour son montant plein sur la période.
                recurrenceFrequency: planned.isOneShot ? .monthly : planned.frequency
            )
            if planned.isOneShot {
                let receivedBefore = incomeHistory.filter { $0.date >= planned.createdAt && $0.date < periodStart }
                let alreadyReceived = !RecurringChargeMatching.paidRepresentativeIds(
                    recurringExpenses: [transient],
                    paidCandidates: receivedBefore,
                    profileId: profileId
                ).isEmpty
                if alreadyReceived {
                    remove(id: planned.id, profileId: profileId)
                    return nil
                }
            }
            return transient
        }
    }
}

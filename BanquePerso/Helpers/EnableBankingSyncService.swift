import Foundation
import SwiftData
import SwiftUI

// MARK: - Santé de synchronisation (alertes utilisateur)

/// Nature d'un problème de sync à signaler à l'utilisateur via bannière.
enum SyncIssueKind: String, Codable {
    case sessionExpired       // 401 pendant le sync → reconnexion bancaire requise
    case fetchFailed          // un ou plusieurs comptes n'ont pas pu être récupérés (réseau/banque)
    case massDeletionBlocked  // un garde-fou a empêché une suppression anormale (protège tes données)
}

struct SyncIssue: Codable, Equatable {
    var kind: SyncIssueKind
    var detail: String?
    var date: Date
}

/// Persiste le dernier problème de sync par profil (UserDefaults scopé) pour l'afficher en bannière.
/// Effacé automatiquement dès qu'un sync réussit sans incident.
enum SyncHealthStore {
    static let didChangeNotification = Notification.Name("SyncHealthDidChange")

    private static func key(_ profileId: String) -> String { "syncHealthIssue_\(profileId)" }

    static func record(_ kind: SyncIssueKind, detail: String? = nil, profileId: String) {
        let issue = SyncIssue(kind: kind, detail: detail, date: Date())
        guard let data = try? JSONEncoder().encode(issue) else { return }
        UserDefaults.standard.set(data, forKey: key(profileId))
        AppLogger.data.warning("SyncHealth: \(kind.rawValue) (\(detail ?? "")) profil \(profileId)")
        postChange(profileId: profileId)
    }

    static func current(profileId: String) -> SyncIssue? {
        guard let data = UserDefaults.standard.data(forKey: key(profileId)),
              let issue = try? JSONDecoder().decode(SyncIssue.self, from: data) else { return nil }
        return issue
    }

    // MARK: Échecs de fetch débouncés (2 syncs ratés consécutifs avant bannière)

    private static func failStreakKey(_ profileId: String) -> String { "syncHealthFetchFailStreak_\(profileId)" }

    /// Un échec de fetch isolé (hoquet bancaire transitoire) ne mérite pas d'alerter :
    /// la bannière `fetchFailed` n'est enregistrée qu'à partir du 2e sync raté d'affilée.
    /// Le compteur est remis à zéro par `clear()` (appelé à chaque sync sans incident).
    static func recordFetchFailure(detail: String? = nil, profileId: String) {
        let streak = UserDefaults.standard.integer(forKey: failStreakKey(profileId)) + 1
        UserDefaults.standard.set(streak, forKey: failStreakKey(profileId))
        guard streak >= 2 else {
            AppLogger.data.info("SyncHealth: échec fetch isolé (1er d'affilée), bannière différée — profil \(profileId)")
            return
        }
        record(.fetchFailed, detail: detail, profileId: profileId)
    }

    static func clear(profileId: String) {
        UserDefaults.standard.removeObject(forKey: failStreakKey(profileId))
        guard UserDefaults.standard.data(forKey: key(profileId)) != nil else { return }
        UserDefaults.standard.removeObject(forKey: key(profileId))
        postChange(profileId: profileId)
    }

    private static func postChange(profileId: String) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: didChangeNotification, object: profileId)
        }
    }
}

private enum TransactionMergeEngine {
    static func merchantCoreTokensForMerge(_ value: String) -> Set<String> {
        let cleaned = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "\\", with: " ")
            .replacingOccurrences(of: "*", with: " ")
            .replacingOccurrences(of: "CB", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "carte", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "\\d+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return tokenSet(cleaned)
    }

    static func tokenSet(_ normalized: String) -> Set<String> {
        Set(
            normalized
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count >= 3 }
        )
    }

    static func jaccard(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let union = lhs.union(rhs).count
        guard union > 0 else { return 0 }
        return Double(lhs.intersection(rhs).count) / Double(union)
    }

    static func hasStrongCommonMerchantToken(_ lhs: Set<String>, _ rhs: Set<String>) -> Bool {
        let stopwords: Set<String> = [
            "fr", "it", "de", "es", "nl", "be",
            "paris", "roma", "orly", "aeroport", "aerogare", "pending",
            "carte", "paiement", "transaction"
        ]
        return !lhs.intersection(rhs).filter { token in
            token.count >= 5 && !stopwords.contains(token)
        }.isEmpty
    }
}

private enum EnableBankingHistoryCategoryEngine {
    /// Opération passée avec libellé déjà normalisé et découpé : préparée une fois par import, pas une fois par transaction.
    struct HistoryEntry {
        let key: String
        let tokens: Set<String>
        let cents: Int
        let category: Category
    }

    static func makeEntry(key: String, amount: Double, category: Category) -> HistoryEntry {
        HistoryEntry(key: key, tokens: tokenSet(key), cents: cents(amount), category: category)
    }

    static func suggestCategory(history: [HistoryEntry], amount: Double, needleKey: String) -> Category? {
        if needleKey.isEmpty { return nil }
        let target = cents(amount)

        let sameLabel = history.filter { $0.key == needleKey }
        if let exact = sameLabel.first(where: { $0.cents == target }) ?? sameLabel.first {
            return exact.category
        }

        let needleTokens = tokenSet(needleKey)
        var best: (score: Double, category: Category)?
        for entry in history where !entry.key.isEmpty {
            let score = jaccard(needleTokens, entry.tokens)
            if score == 0 { continue }
            let final = score + (entry.cents == target ? 0.25 : 0.0)
            if final > (best?.score ?? 0) { best = (final, entry.category) }
        }
        guard let best, best.score >= 0.55 else { return nil }
        return best.category
    }

    private static func cents(_ amount: Double) -> Int {
        Int((amount * 100).rounded())
    }

    private static func tokenSet(_ normalized: String) -> Set<String> {
        Set(
            normalized
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count >= 3 }
        )
    }

    private static func jaccard(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let union = lhs.union(rhs).count
        guard union > 0 else { return 0 }
        return Double(lhs.intersection(rhs).count) / Double(union)
    }
}

// MARK: - Models pour le résumé d'import

struct ImportedTransactionSummary: Identifiable, Codable, Equatable {
    var id = UUID()
    let date: Date
    let label: String
    let amount: Double
    let accountName: String
    let isCredit: Bool
    /// Opération annoncée mais pas encore débitée (PDNG/OTHR). Optionnel : absent des résumés déjà enregistrés.
    var isPending: Bool?
}

extension EnableBankingService {
    private static var historyCategoryKeyCache: [String: String] = [:]
    private static var historyCategoryKeyCacheOrder: [String] = []
    private static let historyCategoryKeyCacheLimit = 10_000

    private static func cachedNormalizedAutoCategoryKey(_ raw: String) -> String {
        if let cached = historyCategoryKeyCache[raw] { return cached }
        let computed = normalizedAutoCategoryKey(raw)
        historyCategoryKeyCache[raw] = computed
        historyCategoryKeyCacheOrder.append(raw)
        if historyCategoryKeyCacheOrder.count > historyCategoryKeyCacheLimit {
            let dropCount = historyCategoryKeyCacheOrder.count - historyCategoryKeyCacheLimit
            let dropped = historyCategoryKeyCacheOrder.prefix(dropCount)
            for key in dropped {
                historyCategoryKeyCache.removeValue(forKey: key)
            }
            historyCategoryKeyCacheOrder.removeFirst(dropCount)
        }
        return computed
    }

    /// Normalise un "cœur merchant" pour le matching PDNG <-> BOOK.
    /// Cas Boursorama : le BOOK peut contenir "CARTE ... CB*1234" alors que le PDNG
    /// est plutôt "CARREFOUR\\PARIS\\ FR". On doit ignorer ces tokens instables.
    private static func merchantCoreTokensForMerge(_ s: String) -> Set<String> {
        TransactionMergeEngine.merchantCoreTokensForMerge(s)
    }

    private static func tokenSet(_ normalized: String) -> Set<String> {
        TransactionMergeEngine.tokenSet(normalized)
    }

    private static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        TransactionMergeEngine.jaccard(a, b)
    }

    private static func hasStrongCommonMerchantToken(_ a: Set<String>, _ b: Set<String>) -> Bool {
        TransactionMergeEngine.hasStrongCommonMerchantToken(a, b)
    }

#if DEBUG
    static func debugMerchantCoreTokensForMerge(_ s: String) -> Set<String> {
        merchantCoreTokensForMerge(s)
    }

    static func debugJaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        jaccard(a, b)
    }

    static func debugHasStrongCommonMerchantToken(_ a: Set<String>, _ b: Set<String>) -> Bool {
        hasStrongCommonMerchantToken(a, b)
    }
#endif

    private static func normalizedAutoCategoryKey(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "\\d+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Historique récent catégorisé, base des suggestions pendant un import.
    /// Lu une seule fois par import : auparavant ces 2000 opérations étaient relues pour **chaque** transaction reçue.
    @MainActor
    private static func loadCategoryHistory(modelContext: ModelContext) -> [EnableBankingHistoryCategoryEngine.HistoryEntry] {
        // Scanne un historique récent limité (rapide) et filtre en mémoire.
        // (Les prédicats SwiftData sur enums + nil-checks peuvent devenir coûteux à typer/compiler.)
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 2000
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        return fetched.compactMap { t in
            guard !t.isHidden, t.type == .expense, !t.isPendingBankBooking, let category = t.category else { return nil }
            return EnableBankingHistoryCategoryEngine.makeEntry(
                key: cachedNormalizedAutoCategoryKey("\(t.merchant) \(t.note)"),
                amount: t.amount,
                category: category
            )
        }
    }

    /// Heuristique : si on a déjà une transaction BOOK similaire, réutiliser sa catégorie.
    /// Objectif : catégoriser automatiquement les OTHR/PDNG en se basant sur l’historique.
    private static func suggestCategoryFromHistory(
        _ history: [EnableBankingHistoryCategoryEngine.HistoryEntry],
        amount: Double,
        merchant: String,
        note: String
    ) -> Category? {
        EnableBankingHistoryCategoryEngine.suggestCategory(
            history: history,
            amount: amount,
            needleKey: cachedNormalizedAutoCategoryKey("\(merchant) \(note)")
        )
    }

    /// N'écrit que si la valeur change : réassigner une propriété SwiftData à l'identique salit l'objet, force une
    /// sauvegarde et fait croire à une mise à jour. Retourne `true` si la valeur a changé.
    @discardableResult
    private static func assign<Value: Equatable>(
        _ value: Value,
        to keyPath: ReferenceWritableKeyPath<Transaction, Value>,
        of transaction: Transaction
    ) -> Bool {
        guard transaction[keyPath: keyPath] != value else { return false }
        transaction[keyPath: keyPath] = value
        return true
    }

    private static func shouldPreferHistoryCategory(for t: Transaction) -> Bool {
        // Pour les opérations à venir (PDNG/OTHR), la suggestion "par historique" est souvent
        // plus fiable que la catégorie générique.
        if t.isPendingBankBooking { return true }
        // Sinon, on ne force pas si une catégorie explicite est déjà choisie.
        return (t.category == nil) || (t.category?.name == "Autres")
    }

    /// Si Enable Banking renvoie une transaction `BOOK` alors qu’on a déjà une transaction en
    /// statut `PDNG`/`OTHR` pour la même opération, on fusionne au lieu d’insérer un doublon.
    /// - Parameter candidates: opérations en attente du compte (les seules qui peuvent correspondre). Parcourir tout
    ///   l'historique du compte pour chaque opération reçue figeait l'écran pendant la synchro.
    private static func findPendingToMergeIntoBooked(
        candidates: [Transaction],
        bookedDate: Date,
        amount: Double,
        merchantCore: String,
        type: TransactionType
    ) -> Transaction? {
        let cal = Calendar.current
        let day = cal.startOfDay(for: bookedDate)
        let windowStart = cal.date(byAdding: .day, value: -2, to: day) ?? day
        let windowEnd = cal.date(byAdding: .day, value: 3, to: day) ?? day
        let targetAmount = amount
        // Matching PDNG/BOOK : on utilise des tokens "merchant core" propres et stables.
        let needleTokens = merchantCoreTokensForMerge(merchantCore)

        var best: (delta: TimeInterval, tx: Transaction)?

        for cand in candidates {
            guard !cand.isDeleted, !cand.isHidden else { continue }
            guard cand.type == type else { continue }
            guard let status = cand.bankTransactionStatus?.uppercased() else { continue }
            guard status == "PDNG" || status == "OTHR" else { continue }
            guard cand.date >= windowStart && cand.date < windowEnd else { continue }
            // Tolérance légère pour absorber les petits écarts d'arrondi.
            guard abs(cand.amount - targetAmount) <= 0.02 else { continue }

            // Pour comparer la même opération malgré wording bancaire instable,
            // on compare uniquement le "cœur" marchand.
            let candMerchantForCore = cand.merchant.isEmpty ? EBTransaction.merchantPart(from: cand.note) : cand.merchant
            let candTokens = merchantCoreTokensForMerge(candMerchantForCore)
            let similarity = jaccard(needleTokens, candTokens)

            // Au lieu d'une égalité stricte (trop fragile : CARTE/lieu/CB*),
            // on accepte une similarité suffisante.
            let delta = abs(cand.date.timeIntervalSince(bookedDate))
            if similarity >= 0.45
                || (delta <= 86_400 && similarity >= 0.30)
                || (delta <= 3 * 86_400 && hasStrongCommonMerchantToken(needleTokens, candTokens)) {
                if best == nil || delta < best!.delta { best = (delta, cand) }
            }
        }

        return best?.tx
    }

    /// Supprime les comptes EB orphelins (appartenant à un autre profil) et leurs transactions.
    /// Appelé au démarrage et à chaque switch de profil — indépendamment du sync EB.
    /// N'agit que si des comptes EB sont en cache pour ce profil (sécurité : ne supprime jamais
    /// quand on ne sait pas quels UIDs sont légitimes).
    @MainActor
    static func cleanOrphanedEBAccounts(modelContext: ModelContext, profileId: String? = nil) {
        let ebAccounts = loadCachedAccounts(profileId: profileId)
        guard !ebAccounts.isEmpty else { return }
        let linkedUids = Set(ebAccounts.map(\.uid))
        let existingAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let validAccountIds = Set(existingAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return true }
            return linkedUids.contains(fid)
        }.map(\.id))

        var deletedCount = 0

        // 1) Nettoyer les comptes EB orphelins (finaryAccountId absent du Keychain de ce profil).
        //    Si le compte a des transactions, on le détache seulement (finaryAccountId = nil) pour
        //    préserver l'historique. Supprimer un compte avec transactions causerait une perte de
        //    données irréversible si les UIDs EB ont changé suite à une reconnexion.
        let orphaned = existingAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return false }
            return !linkedUids.contains(fid)
        }
        for acc in orphaned {
            if acc.transactions.isEmpty {
                modelContext.delete(acc)
                deletedCount += 1
            } else {
                acc.finaryAccountId = nil
                AppLogger.data.warning("cleanOrphanedEBAccounts: compte « \(acc.name) » détaché (UID absent du cache), \(acc.transactions.count) transaction(s) préservée(s)")
            }
        }

        // 2) Filet de sécurité : supprimer les transactions PDNG/OTHR orphelines
        //    (account nil, ou account supprimé mais cascade SwiftData non appliquée)
        var pendingDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR"
            }
        )
        pendingDescriptor.fetchLimit = 1000
        let pendingTxs = (try? modelContext.fetch(pendingDescriptor)) ?? []
        var txDeleted = 0
        for tx in pendingTxs {
            if tx.account == nil || !validAccountIds.contains(tx.account!.id) {
                modelContext.delete(tx)
                txDeleted += 1
            }
        }

        if deletedCount > 0 || txDeleted > 0 {
            modelContext.safeSave()
            AppLogger.data.info("cleanOrphanedEBAccounts: supprimé \(deletedCount) compte(s) + \(txDeleted) transaction(s) PDNG orpheline(s)")
        }
    }

    // MARK: - Masquage des empreintes bancaires périmées

    /// Nb de jours au-delà de la date d'exécution prévue après lesquels une opération « à venir »
    /// (PDNG/OTHR) est considérée comme une empreinte relâchée sans débit (Uber, hôtels, location).
    /// Les vraies opérations sont comptabilisées (BOOK) en 1 à 4 jours ouvrés (7 j couvre un
    /// week-end + jour férié). Un masquage prématuré est de toute façon auto-corrigé : une opération
    /// qui passe finalement en BOOK est ré-affichée (voir la transition pending → BOOK à l'import).
    static let stalePendingMaxDays = 7

    /// Masque les opérations « à venir » restées non comptabilisées trop longtemps : une empreinte
    /// bancaire relâchée sans débit disparaît de l'API bancaire mais reste en base côté app. Après
    /// `stalePendingMaxDays` jours au-delà de sa date prévue, on la masque (`isHidden = true`) pour la
    /// retirer du « à venir » et du solde projeté — SANS la supprimer : réversible (menu → Afficher),
    /// conservée dans l'historique complet, et stable au re-sync (l'import ne réactive jamais un
    /// masquage). Ne touche jamais aux opérations à date future (virements programmés).
    @MainActor
    static func hideStalePendingTransactions(modelContext: ModelContext) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -stalePendingMaxDays, to: Date()) ?? Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                !t.isHidden
                    && (t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR")
                    && t.date < cutoff
            }
        )
        descriptor.fetchLimit = 500
        let stale = (try? modelContext.fetch(descriptor)) ?? []
        guard !stale.isEmpty else { return }
        for tx in stale { tx.isHidden = true }
        AppLogger.data.info("EB sync: \(stale.count) opération(s) « à venir » périmée(s) masquée(s) (empreintes non débitées > \(stalePendingMaxDays)j)")
        modelContext.safeSave(origin: "hideStalePendingTransactions")
    }

    // MARK: - Détacher un compte EB sans effacer l’historique

    private static let ebDetachedRelinkUDKeyPrefix = "ebDetachedRelink_v1_"

    private static func ebDetachedRelinkKey(profileId: String) -> String {
        "\(ebDetachedRelinkUDKeyPrefix)\(profileId)"
    }

    private static func loadEBDetachedRelinkMap(profileId: String) -> [String: String] {
        let key = ebDetachedRelinkKey(profileId: profileId)
        guard let data = UserDefaults.standard.data(forKey: key),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    private static func saveEBDetachedRelinkMap(_ map: [String: String], profileId: String) {
        let key = ebDetachedRelinkKey(profileId: profileId)
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func removeEBDetachedRelinkEntry(uid: String, profileId: String) {
        var m = loadEBDetachedRelinkMap(profileId: profileId)
        m.removeValue(forKey: uid)
        saveEBDetachedRelinkMap(m, profileId: profileId)
    }

    /// Désactive le lien Enable Banking sur le compte local **sans** supprimer le compte ni les transactions
    /// (contrairement à `cleanOrphanedEBAccounts`, qui traitait l’exclusion comme une suppression).
    /// Mémorise l’UUID du compte pour réassocier le même UID EB au prochain sync si l’utilisateur réactive le toggle.
    @MainActor
    static func detachLocalAccountPreservingEBHistory(uid: String, modelContext: ModelContext, profileId: String) {
        let all = (try? modelContext.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\Account.sortOrder)]))) ?? []
        var relink = loadEBDetachedRelinkMap(profileId: profileId)
        for acc in all where acc.finaryAccountId == uid {
            relink[uid] = acc.id.uuidString
            acc.finaryAccountId = nil
        }
        saveEBDetachedRelinkMap(relink, profileId: profileId)
        modelContext.safeSave()
    }

    private enum TransactionsImportMode {
        case fullSync
        case incrementalRefresh
    }

    /// Réponses paginées ou banques (ex. Boursorama) peuvent renvoyer deux fois la même opération avec le même `stableExternalId`.
    private static func dedupeIncomingEBTransactions(_ txs: [EBTransaction], accountUid: String) -> [EBTransaction] {
        var seen = Set<String>()
        var out: [EBTransaction] = []
        for tx in txs {
            let sid = tx.stableExternalId(accountUid: accountUid)
            if seen.contains(sid) { continue }
            seen.insert(sid)
            out.append(tx)
        }
        return out
    }

    /// Identifiants possibles selon ce que la banque envoie (réf. / id) — évite un second import si seul l’un des deux était présent avant.
    private static func ebImportLookupCandidateIds(accountUid: String, tx: EBTransaction) -> [String] {
        let ref = tx.entryReference?.trimmingCharacters(in: .whitespaces) ?? ""
        let tid = tx.transactionId?.trimmingCharacters(in: .whitespaces) ?? ""
        var ids: [String] = []
        if !ref.isEmpty { ids.append("eb_\(accountUid)_\(ref)") }
        if !tid.isEmpty { ids.append("eb_\(accountUid)_\(tid)") }
        ids.append(tx.stableExternalId(accountUid: accountUid))
        return Array(Set(ids))
    }

    /// Conserve les champs bruts renvoyés par l’API Enable Banking (dates ISO, références) pour debug et comparaison avec l’app banque.
    private static func applyEnableBankingAPIMetadata(to t: Transaction, tx: EBTransaction) {
        assign(tx.bookingDate, to: \.ebBookingDateRaw, of: t)
        assign(tx.valueDate, to: \.ebValueDateRaw, of: t)
        assign(tx.transactionDate, to: \.ebTransactionDateRaw, of: t)
        assign(tx.entryReference, to: \.ebEntryReferenceRaw, of: t)
        assign(tx.transactionId, to: \.ebTransactionIdRaw, of: t)
        assign(tx.referenceNumber, to: \.ebReferenceNumber, of: t)
        assign(tx.apiNote, to: \.ebApiNote, of: t)
        assign(tx.responseKeysSample, to: \.ebResponseKeysSample, of: t)
    }

    /// Récupère les transactions d'un compte avec **dégradation de fenêtre**.
    ///
    /// Certaines banques (Boursorama) renvoient une **erreur** quand la fenêtre demandée est trop
    /// large (ex. 2 ans). Avant, le compte était abandonné (`return nil`) → on perdait TOUTES ses
    /// transactions. On essaie désormais des fenêtres décroissantes ; on ne renonce qu'après l'échec
    /// de **toutes** les tentatives.
    ///
    /// - `degradeOnEmpty: true` (full sync) : si une fenêtre réussit mais est vide, on continue vers
    ///   une autre fenêtre pour maximiser l'historique récupéré.
    /// - `degradeOnEmpty: false` (incrémental) : un succès vide est accepté tel quel (refresh léger),
    ///   la dégradation ne sert qu'à survivre à une **erreur** sur la fenêtre primaire.
    /// Issue du fetch d'un compte : succès (avec transactions éventuelles) ou échec (avec l'erreur,
    /// pour distinguer session expirée vs simple problème réseau et alerter l'utilisateur).
    enum AccountFetchOutcome {
        case ok(eb: EBAccount, txs: [EBTransaction])
        case failed(eb: EBAccount, error: EnableBankingError)
    }

    private static func fetchTransactionsWithWindowDegradation(
        eb: EBAccount,
        primaryFrom: Date?,
        degradeOnEmpty: Bool,
        profileId: String
    ) async -> AccountFetchOutcome {
        let cal = Calendar.current
        let ninetyDaysAgo = cal.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let thirtyDaysAgo = cal.date(byAdding: .day, value: -30, to: Date()) ?? Date()

        // Fenêtre demandée d'abord, puis fenêtres plus courtes (mieux tolérées), puis sans date.
        var windows: [Date?] = [primaryFrom, ninetyDaysAgo, thirtyDaysAgo, nil]
        windows = windows.enumerated().filter { idx, w in
            idx == 0 || w != windows[idx - 1]
        }.map(\.element)

        var sawSuccess = false
        var lastError: EnableBankingError?
        // 2 passages max : la plupart des erreurs Boursorama (5xx / timeout) sont transitoires
        // et réussissent quelques secondes plus tard. Un retry évite une bannière « sync
        // incomplète » pour un simple hoquet bancaire.
        for attempt in 0..<2 {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                AppLogger.network.info("EB sync: retry des fenêtres pour \(eb.name ?? eb.uid) après échec transitoire")
            }
            for from in windows {
                switch await fetchTransactions(accountUid: eb.uid, dateFrom: from, profileId: profileId) {
                case .success(let fetched):
                    sawSuccess = true
                    if !fetched.isEmpty { return .ok(eb: eb, txs: fetched) }
                    if !degradeOnEmpty { return .ok(eb: eb, txs: []) } // incrémental : succès vide = on s'arrête là
                case .failure(let err):
                    lastError = err
                    if case .notAuthenticated = err {
                        // Session morte : les autres fenêtres et un retry donneront le même 401.
                        return .failed(eb: eb, error: err)
                    }
                    AppLogger.network.warning("EB sync: fenêtre \(from.map { "\($0)" } ?? "sans date") échouée pour \(eb.name ?? eb.uid) — dégradation. \(err.localizedDescription)")
                }
            }
            if sawSuccess { break } // fenêtres OK mais vides : inutile de refaire un passage
        }

        if !sawSuccess {
            AppLogger.network.error("EB sync: toutes les fenêtres ont échoué pour \(eb.name ?? eb.uid): \(lastError?.localizedDescription ?? "?")")
            return .failed(eb: eb, error: lastError ?? .invalidResponse)
        }
        return .ok(eb: eb, txs: []) // au moins un succès, mais aucune transaction
    }

    @MainActor
    private static func importAccountsAndTransactions(
        modelContext: ModelContext,
        mode: TransactionsImportMode,
        profileId: String? = nil,
        forceHistory: Bool = false,
        onProgress: ((String, Double) -> Void)? = nil
    ) async -> Result<(imported: [ImportedTransactionSummary], skipped: Int, completeness: ImportCompleteness), EnableBankingError> {
        // Résolu dès l'entrée : TOUS les appels API de ce sync doivent être signés avec les
        // credentials de CE profil (le BGTask synchronise aussi les profils non actifs).
        let resolvedPid = profileId ?? ProfileStore.shared.activeProfile.id.uuidString
        let ebAccounts = loadCachedAccounts(profileId: resolvedPid)
        let ownerId = UUID(uuidString: resolvedPid)

        switch mode {
        case .fullSync:
            guard !ebAccounts.isEmpty else { return .failure(.notAuthenticated) }
        case .incrementalRefresh:
            guard !ebAccounts.isEmpty else {
                return .success((imported: [], skipped: 0, completeness: .failed))
            }
        }

        if mode == .fullSync {
            onProgress?("Synchronisation des comptes…", 0.1)
        }

        let existingAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        var accountMap: [String: Account] = [:]

        let linkedUids = Set(ebAccounts.map(\.uid))

        // Nettoyage des comptes EB orphelins (UID absent du cache Keychain de ce profil).
        // Les comptes AVEC transactions sont seulement détachés (finaryAccountId = nil) pour éviter
        // toute perte de données lors d'une reconnexion EB qui change les UIDs d'autorisation.
        let orphanedAccounts = existingAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return false }
            return !linkedUids.contains(fid)
        }
        if !orphanedAccounts.isEmpty {
            var deleted = 0, detached = 0
            for acc in orphanedAccounts {
                if acc.transactions.isEmpty {
                    modelContext.delete(acc)
                    deleted += 1
                } else {
                    acc.finaryAccountId = nil
                    detached += 1
                }
            }
            if deleted > 0 { AppLogger.data.info("EB sync: supprimé \(deleted) compte(s) orphelin(s) vide(s)") }
            if detached > 0 { AppLogger.data.warning("EB sync: détaché \(detached) compte(s) orphelin(s) avec transactions (historique préservé)") }
        }

        // 1) Comptes — fullSync : `fetchBalances` en parallèle pour tous les comptes, puis application sur SwiftData.
        var prefetchedBalancesByUid: [String: Double] = [:]
        if mode == .fullSync {
            await withTaskGroup(of: (String, Double?).self) { group in
                for eb in ebAccounts {
                    let uid = eb.uid
                    group.addTask {
                        guard case .success(let balances) = await fetchBalances(accountUid: uid, profileId: resolvedPid),
                              let amountStr = preferredBalanceAmount(from: balances),
                              let value = Double(amountStr) else {
                            return (uid, nil)
                        }
                        return (uid, value)
                    }
                }
                for await (uid, value) in group {
                    if let value { prefetchedBalancesByUid[uid] = value }
                }
            }
        }

        for (index, eb) in ebAccounts.enumerated() {
            let isSav = (eb.cashAccountType?.uppercased() == "SVGS")
                || Account.isSavingsFromName(eb.name ?? eb.iban ?? "Compte")

            if let existing = existingAccounts.first(where: { $0.finaryAccountId == eb.uid }) {
                accountMap[eb.uid] = existing

                if mode == .fullSync, let newBal = prefetchedBalancesByUid[eb.uid] {
                    existing.balance = newBal
                }
            } else {
                let pid = resolvedPid
                let relinkMap = loadEBDetachedRelinkMap(profileId: pid)
                if let relinkUUIDStr = relinkMap[eb.uid],
                   let relinkUUID = UUID(uuidString: relinkUUIDStr),
                   let reattached = existingAccounts.first(where: { $0.id == relinkUUID }) {
                    reattached.finaryAccountId = eb.uid
                    accountMap[eb.uid] = reattached
                    if mode == .fullSync, let newBal = prefetchedBalancesByUid[eb.uid] {
                        reattached.balance = newBal
                    }
                    removeEBDetachedRelinkEntry(uid: eb.uid, profileId: pid)
                } else {
                    let sortOrder: Int = {
                        switch mode {
                        case .fullSync:
                            return existingAccounts.count
                        case .incrementalRefresh:
                            return existingAccounts.count + accountMap.count
                        }
                    }()

                    let acc = Account(
                        name: eb.name ?? eb.iban ?? "Compte bancaire",
                        balance: 0,
                        isSavings: isSav,
                        sortOrder: sortOrder,
                        iconName: Account.iconFor(name: eb.name ?? "", isSavings: isSav),
                        finaryAccountId: eb.uid,
                        showInEpargneSection: isSav
                    )
                    modelContext.insert(acc)
                    accountMap[eb.uid] = acc

                    if mode == .fullSync, let bal = prefetchedBalancesByUid[eb.uid] {
                        acc.balance = bal
                    }
                }
            }

            _ = index
        }

        mergeDuplicateLinkedAccounts(
            modelContext: modelContext,
            accountMap: accountMap,
            linkedUids: linkedUids
        )

        modelContext.safeSave()

        if mode == .fullSync {
            onProgress?("Chargement des transactions…", 0.3)
        }

        // 2) Pré-chargements pour import transactionnel
        let allCats = (try? modelContext.fetch(FetchDescriptor<Category>())) ?? []
        let catById: [UUID: Category] = allCats.reduce(into: [:]) { $0[$1.id] = $1 }
        let activeRules = ((try? modelContext.fetch(FetchDescriptor<AutoCategorizationRule>())) ?? []).filter { $0.isActive }

        var importedSummaries: [ImportedTransactionSummary] = []
        var totalSkipped = 0
        var didUpdateExistingTransactions = 0

        let twoYearsAgo = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? Date()

        // 3) Choix de la période
        let minDate: Date
        switch mode {
        case .fullSync:
            if forceHistory {
                minDate = twoYearsAgo
            } else {
                var descriptor = FetchDescriptor<Transaction>()
                descriptor.fetchLimit = 1
                let hasAnyTx = (try? modelContext.fetch(descriptor))?.isEmpty == false
                minDate = hasAnyTx ? FinaryAPIService.incrementalSyncMinDate(modelContext: modelContext) : twoYearsAgo
            }
        case .incrementalRefresh:
            // Fenêtre élargie pour conserver les opérations à venir (PDNG/OTHR), surtout Boursorama
            // où certaines opérations futures évoluent sur plusieurs jours.
            let fourteenDaysAgo = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
            var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 1
            let hasExistingTransactions = (try? modelContext.fetch(descriptor))?.first != nil
            minDate = hasExistingTransactions ? fourteenDaysAgo : twoYearsAgo
        }

        // 4) Transactions — phase réseau en parallèle pour tous les comptes (fullSync + incremental).
        // L’import SwiftData ci-dessous reste séquentiel (accès non thread-safe au ModelContext).
        var fetchedPairs: [(eb: EBAccount, txs: [EBTransaction])] = []
        var fetchFailures: [EnableBankingError] = []  // pour alerter l'utilisateur (bannière)
        let degradeOnEmpty = (mode == .fullSync)

        var outcomes: [AccountFetchOutcome] = []
        await withTaskGroup(of: AccountFetchOutcome.self) { group in
            for eb in ebAccounts {
                group.addTask {
                    await fetchTransactionsWithWindowDegradation(eb: eb, primaryFrom: minDate, degradeOnEmpty: degradeOnEmpty, profileId: resolvedPid)
                }
            }
            for await outcome in group { outcomes.append(outcome) }
        }
        for outcome in outcomes {
            switch outcome {
            case .ok(let eb, let txs): fetchedPairs.append((eb, txs))
            case .failed(_, let err): fetchFailures.append(err)
            }
        }
        fetchedPairs.sort { a, b in
            let ia = ebAccounts.firstIndex(where: { $0.uid == a.eb.uid }) ?? 0
            let ib = ebAccounts.firstIndex(where: { $0.uid == b.eb.uid }) ?? 0
            return ia < ib
        }

        // Santé de sync : signaler les problèmes de connexion à l'utilisateur (effacé si tout va bien).
        let hadSessionExpiry = fetchFailures.contains { if case .notAuthenticated = $0 { return true } else { return false } }
        if hadSessionExpiry {
            SyncHealthStore.record(.sessionExpired, profileId: resolvedPid)
        } else if !fetchFailures.isEmpty {
            SyncHealthStore.recordFetchFailure(detail: "\(fetchFailures.count) compte(s)", profileId: resolvedPid)
        } else {
            SyncHealthStore.clear(profileId: resolvedPid)
        }

        // --- Phase import : toujours séquentielle (accès SwiftData non thread-safe) ---
        let categoryHistory = fetchedPairs.contains { !$0.txs.isEmpty } ? loadCategoryHistory(modelContext: modelContext) : []
        for (index, pair) in fetchedPairs.enumerated() {
            let eb = pair.eb
            let txsRaw = pair.txs
            if mode == .fullSync {
                let progress = 0.3 + 0.6 * Double(index) / Double(max(1, ebAccounts.count))
                onProgress?("Transactions \(eb.name ?? "compte")…", progress)
            }

            let txs = txsRaw

            guard !txs.isEmpty else { continue }
            guard let linkedAccount = accountMap[eb.uid] else { continue }

            let txsForImport = dedupeIncomingEBTransactions(txs, accountUid: eb.uid)

            BankingSyncDiagnostics.recordImportSnapshotIfBoursorama(
                eb: eb,
                linkedAccount: linkedAccount,
                rawTxs: txs,
                dedupedTxs: txsForImport
            )

            // Batch fetch : charger toutes les transactions avec un finaryTransactionId en une seule requête
            // au lieu de N requêtes individuelles (N = nombre de transactions à importer × ~3 candidates).
            var importIdLookup: [String: Transaction] = {
                var descriptor = FetchDescriptor<Transaction>(
                    predicate: #Predicate<Transaction> { t in t.finaryTransactionId != nil },
                    sortBy: [SortDescriptor(\.date, order: .reverse)]
                )
                if mode == .incrementalRefresh {
                    descriptor.fetchLimit = 2000
                }
                let all = (try? modelContext.fetch(descriptor)) ?? []
                var dict: [String: Transaction] = [:]
                for t in all {
                    if let fid = t.finaryTransactionId, !fid.isEmpty {
                        dict[fid] = t
                    }
                }
                return dict
            }()

            // Pré-construire un dictionnaire heuristique pour le compte lié (évite O(n) par transaction importée).
            // La clé contient le jour : seules les opérations des dates reçues peuvent correspondre.
            var heuristicLookup: [String: Transaction] = {
                let firstDay = Calendar.current.startOfDay(for: txsForImport.map(\.parsedDate).min() ?? .distantPast)
                let descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in t.date >= firstDay })
                var dict: [String: Transaction] = [:]
                for t in (try? modelContext.fetch(descriptor)) ?? [] where t.account?.id == linkedAccount.id {
                    dict[normalizedHeuristicDedupeKey(t)] = t
                }
                return dict
            }()

            var pendingCandidates: [Transaction] = {
                let descriptor = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
                    t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR"
                })
                return ((try? modelContext.fetch(descriptor)) ?? []).filter { $0.account?.id == linkedAccount.id }
            }()

            // Track heuristic keys inserted during THIS batch to catch within-batch duplicates
            // (e.g. Boursorama sends same PDNG op twice with different external IDs).
            var insertedHeuristicKeys = Set<String>()
            // Track merchant-only keys intra-batch : si EB renvoie la même opération 2× dans
            // la même réponse avec des références différentes (ex: MARCHAND 1234567 + 2 CB*1234).
            var insertedMerchantKeys = Set<String>()

            for tx in txsForImport {
                let canonicalExternalId = tx.stableExternalId(accountUid: eb.uid)

                let existing: Transaction? = ebImportLookupCandidateIds(accountUid: eb.uid, tx: tx)
                    .compactMap { importIdLookup[$0] }
                    .first

                if let existing {
                    var didChange = false
                    let statusUpper = tx.status?.uppercased()
                    let previousStatus = existing.bankTransactionStatus?.uppercased()
                    // Empreinte finalement débitée : une opération « à venir » masquée (auto ou via
                    // « Ignorer ») qui passe en BOOK est un vrai débit → on la ré-affiche pour qu'elle
                    // recompte dans les totaux. On ne dé-masque QUE la transition pending → BOOK,
                    // jamais un masquage manuel d'une opération déjà comptabilisée.
                    if existing.isHidden,
                       previousStatus == "PDNG" || previousStatus == "OTHR",
                       statusUpper == "BOOK" {
                        existing.isHidden = false
                        didChange = true
                    }
                    if assign(statusUpper, to: \.bankTransactionStatus, of: existing) { didChange = true }
                    if assign(tx.parsedDate, to: \.date, of: existing) { didChange = true }
                    if assign(tx.label, to: \.note, of: existing) { didChange = true }
                    if assign(EBTransaction.merchantPart(from: tx.label), to: \.merchant, of: existing) { didChange = true }
                    if existing.finaryTransactionId != canonicalExternalId {
                        existing.finaryTransactionId = canonicalExternalId
                    }
                    if !tx.isCredit, let iban = tx.creditorAccountIban {
                        assign(iban, to: \.creditorIban, of: existing)
                    }
                    Self.applyEnableBankingAPIMetadata(to: existing, tx: tx)
                    if existing.type == .expense, shouldPreferHistoryCategory(for: existing),
                       let cat = suggestCategoryFromHistory(
                        categoryHistory,
                        amount: abs(tx.parsedAmount),
                        merchant: existing.merchant,
                        note: existing.note
                       ), existing.category?.id != cat.id {
                        existing.category = cat
                        didChange = true
                    }

                    // Cas Boursorama : on reçoit d’abord PDNG/OTHR, puis une version BOOK.
                    // Si on met à jour une entrée BOOK existante, on doit aussi supprimer
                    // la transaction pending correspondante (sinon elle reste "à venir"
                    // et apparaît en double).
                    if statusUpper == "BOOK" {
                        let amount = abs(tx.parsedAmount)
                        let merchantCore = existing.merchant
                        if let pendingMatch = findPendingToMergeIntoBooked(
                            candidates: pendingCandidates,
                            bookedDate: tx.parsedDate,
                            amount: amount,
                            merchantCore: merchantCore,
                            type: existing.type
                        ) {
                            // Ne pas supprimer la ligne BOOK que l'on est en train de mettre à jour.
                            if pendingMatch.id != existing.id {
                                // Retirer aussi l'objet des index : la réponse peut encore contenir sa version « en attente »,
                                // et écrire sur un objet supprimé fait planter SwiftData.
                                importIdLookup = importIdLookup.filter { $0.value !== pendingMatch }
                                heuristicLookup = heuristicLookup.filter { $0.value !== pendingMatch }
                                pendingCandidates.removeAll { $0 === pendingMatch }
                                modelContext.delete(pendingMatch)
                                didChange = true
                            }
                        }
                    }
                    totalSkipped += 1
                    if didChange { didUpdateExistingTransactions += 1 }
                    continue
                }

                let statusUpper = (tx.status ?? "").uppercased()
                let type: TransactionType = tx.isCredit ? .income : .expense
                let merchantPart = EBTransaction.merchantPart(from: tx.label)
                let amount = abs(tx.parsedAmount)

                // Merge spécifique Boursorama : l’opération existe déjà en PDNG/OTHR
                // mais Enable Banking reçoit ensuite la version BOOK avec une autre référence.
                // On met à jour l’entrée existante au lieu d’insérer un doublon.
                if statusUpper == "BOOK" {
                    if let pendingMatch = findPendingToMergeIntoBooked(
                        candidates: pendingCandidates,
                        bookedDate: tx.parsedDate,
                        amount: amount,
                        merchantCore: merchantPart,
                        type: type
                    ) {
                        pendingMatch.bankTransactionStatus = statusUpper
                        pendingMatch.date = tx.parsedDate
                        pendingMatch.note = tx.label
                        pendingMatch.merchant = merchantPart
                        if pendingMatch.finaryTransactionId != canonicalExternalId {
                            pendingMatch.finaryTransactionId = canonicalExternalId
                        }
                        if !tx.isCredit, let iban = tx.creditorAccountIban {
                            pendingMatch.creditorIban = iban
                        }
                        Self.applyEnableBankingAPIMetadata(to: pendingMatch, tx: tx)

                        if pendingMatch.type == .expense, shouldPreferHistoryCategory(for: pendingMatch),
                           let cat = suggestCategoryFromHistory(
                            categoryHistory,
                            amount: amount,
                            merchant: pendingMatch.merchant,
                            note: pendingMatch.note
                           ) {
                            pendingMatch.category = cat
                        } else if pendingMatch.type == .income {
                            if pendingMatch.incomeSource == nil || pendingMatch.incomeSource == .other {
                                pendingMatch.incomeSource = FinaryAPIService.suggestIncomeSource(label: pendingMatch.note) ?? .other
                            }
                        }

                        totalSkipped += 1
                        didUpdateExistingTransactions += 1
                        continue
                    }
                }

                let heuristicKey = normalizedHeuristicDedupeKeyForImport(
                    accountId: linkedAccount.id, date: tx.parsedDate,
                    amount: amount, note: tx.label, merchant: merchantPart
                )
                let isLivret = Transaction.isLivretTransfer(text: "\(merchantPart) \(tx.label)", profileId: ownerId)

                if !isLivret, let dup = heuristicLookup[heuristicKey] {
                    var didChange = assign(tx.status?.uppercased(), to: \.bankTransactionStatus, of: dup)
                    if assign(tx.parsedDate, to: \.date, of: dup) { didChange = true }
                    if assign(tx.label, to: \.note, of: dup) { didChange = true }
                    if assign(merchantPart, to: \.merchant, of: dup) { didChange = true }
                    if dup.finaryTransactionId != canonicalExternalId {
                        dup.finaryTransactionId = canonicalExternalId
                    }
                    if !tx.isCredit, let iban = tx.creditorAccountIban {
                        dup.creditorIban = iban
                    }
                    Self.applyEnableBankingAPIMetadata(to: dup, tx: tx)
                    if dup.type == .expense, shouldPreferHistoryCategory(for: dup),
                       let cat = suggestCategoryFromHistory(
                        categoryHistory,
                        amount: amount,
                        merchant: dup.merchant,
                        note: dup.note
                       ), dup.category?.id != cat.id {
                        dup.category = cat
                        didChange = true
                    }
                    totalSkipped += 1
                    if didChange { didUpdateExistingTransactions += 1 }
                    continue
                }

                let merchantKey = merchantOnlyDedupeKeyForImport(
                    accountId: linkedAccount.id, date: tx.parsedDate,
                    amount: amount, merchant: merchantPart
                )

                // Within-batch dedup : même opération envoyée 2× dans la même réponse EB
                if !isLivret, insertedHeuristicKeys.contains(heuristicKey) {
                    totalSkipped += 1
                    continue
                }

                // Within-batch dedup par merchant seul : ex. MARCHAND renvoyé 2× dans le même batch
                if !isLivret, insertedMerchantKeys.contains(merchantKey) {
                    totalSkipped += 1
                    continue
                }

                // Dedup cross-account à l'import : Boursorama envoie la même opération
                // via le compte courant ET le compte carte avec des libellés légèrement différents.
                if let crossDup = findCrossAccountDuplicate(
                    modelContext: modelContext,
                    date: tx.parsedDate,
                    amount: amount,
                    note: tx.label,
                    merchant: merchantPart,
                    excludeAccountId: linkedAccount.id
                ) {
                    var didChange = false
                    // Opération déjà comptabilisée sur l'autre compte : sa copie (carte ↔ courant) ne doit pas la refaire
                    // passer « en attente » ni décaler sa date, sinon elle changerait d'état à chaque synchro.
                    if crossDup.bankTransactionStatus == nil || crossDup.isPendingBankBooking {
                        didChange = assign(tx.status?.uppercased(), to: \.bankTransactionStatus, of: crossDup)
                        if assign(tx.parsedDate, to: \.date, of: crossDup) { didChange = true }
                        Self.applyEnableBankingAPIMetadata(to: crossDup, tx: tx)
                    }
                    if crossDup.type == .expense, shouldPreferHistoryCategory(for: crossDup),
                       let cat = suggestCategoryFromHistory(
                        categoryHistory,
                        amount: amount,
                        merchant: crossDup.merchant,
                        note: crossDup.note
                       ), crossDup.category?.id != cat.id {
                        crossDup.category = cat
                        didChange = true
                    }
                    totalSkipped += 1
                    if didChange { didUpdateExistingTransactions += 1 }
                    continue
                }

                var category: Category?
                var incomeSource: IncomeSource?

                if type == .expense {
                    let wordingLower = tx.label.lowercased()
                    let ruleCategory = activeRules
                        .first(where: { wordingLower.contains($0.keyword.lowercased()) })
                        .flatMap { catById[$0.categoryId] }

                    if let cat = ruleCategory {
                        category = cat
                    } else {
                        let categoryName = FinaryAPIService.suggestExpenseCategoryName(
                            wording: tx.label,
                            rawWording: tx.label
                        )
                        category = (try? FinaryAPIService.fetchOrCreateCategory(name: categoryName, context: modelContext))
                            ?? (try? FinaryAPIService.fetchOrCreateCategory(name: "Autres", context: modelContext))
                    }
                    if category?.name == "Autres",
                       let hist = suggestCategoryFromHistory(
                        categoryHistory,
                        amount: amount,
                        merchant: merchantPart,
                        note: tx.label
                       ) {
                        category = hist
                    }
                    incomeSource = nil
                } else {
                    category = nil
                    incomeSource = FinaryAPIService.suggestIncomeSource(label: tx.label) ?? .other
                }

                let transaction = Transaction(
                    amount: amount,
                    date: tx.parsedDate,
                    note: tx.label,
                    type: type,
                    incomeSource: incomeSource,
                    merchant: merchantPart,
                    account: linkedAccount,
                    category: category,
                    finaryTransactionId: canonicalExternalId,
                    bankTransactionStatus: tx.status?.uppercased(),
                    creditorIban: type == .expense ? tx.creditorAccountIban : nil
                )
                Self.applyEnableBankingAPIMetadata(to: transaction, tx: tx)

                _ = transaction.applyForcedMonthlyRecurringIfNeeded()
                modelContext.insert(transaction)
                if transaction.isPendingBankBooking { pendingCandidates.append(transaction) }
                insertedHeuristicKeys.insert(heuristicKey)
                insertedMerchantKeys.insert(merchantKey)
                
                importedSummaries.append(ImportedTransactionSummary(
                    date: tx.parsedDate,
                    label: tx.label,
                    amount: amount,
                    accountName: eb.name ?? "Compte",
                    isCredit: tx.isCredit,
                    isPending: transaction.isPendingBankBooking
                ))
                
                applyTransferToManualLivretAIfNeeded(
                    transaction: transaction,
                    linkedAccount: linkedAccount,
                    modelContext: modelContext,
                    profileId: ownerId
                )

                // Sauvegarde intermédiaire par lots de 200 pour limiter la pression mémoire
                // sur les gros imports (>1000 transactions).
                if importedSummaries.count.isMultiple(of: 200) {
                    modelContext.safeSave()
                }
            }
        }

        // Incrémental : évite de charger/trier *toutes* les transactions de chaque compte
        // quand EB n’a renvoyé aucun mouvement ni mise à jour (cas fréquent au pull-to-refresh).
        let postImportDataChanged =
            mode == .fullSync || !importedSummaries.isEmpty || didUpdateExistingTransactions > 0
        if postImportDataChanged {
            removeDuplicateTransactions(modelContext: modelContext, accountMap: accountMap, profileId: resolvedPid)
        }

        let currentAccountIds = Set(accountMap.values.filter { !$0.isSavings }.map(\.id))
        applyPendingLivretTransfers(
            modelContext: modelContext,
            currentAccountIds: currentAccountIds,
            includingWithdrawals: mode == .incrementalRefresh,
            profileId: ownerId
        )

        // 🔒 Persiste IMMÉDIATEMENT les transactions importées, AVANT la phase lourde
        // (dedup global + règles auto + détection salaire). Garantit qu'aucune transaction
        // n'est perdue si une étape ultérieure gèle/échoue, et que le sync retourne vite.
        // (Auparavant, le save n'arrivait qu'après la catégorisation : un gel à cette étape
        // faisait perdre TOUT l'import — cas Boursorama re-auth avec libellés volumineux.)
        do {
            try modelContext.save()
        } catch {
            AppLogger.data.error("EB sync: échec sauvegarde SwiftData (import): \(error.localizedDescription)")
        }

        // Seul endroit qui alimente la pastille : tous les chemins (ouverture, pull, tâche de fond) passent ici.
        if let badgeProfileId = UUID(uuidString: resolvedPid) {
            NewTransactionBadge.register(
                importedSummaries,
                profileId: badgeProfileId,
                countsAsNew: mode == .incrementalRefresh
            )
        }

        // Masquer les empreintes bancaires non débitées trop anciennes (Uber, hôtels…) :
        // retire du « à venir » et du solde projeté sans supprimer (réversible, stable au re-sync).
        hideStalePendingTransactions(modelContext: modelContext)

        // Full sync applique déjà les soldes API sur chaque `Account` ; l’import incrémental ne le fait pas.
        if mode == .incrementalRefresh, !ebAccounts.isEmpty {
            await refreshLinkedAccountsBalances(modelContext: modelContext, profileId: resolvedPid)
        }

        // Catégorisation + dedup global : DIFFÉRÉS et non bloquants pour les DEUX modes.
        // Ils ne doivent jamais retarder le retour du sync ni geler l'UI. Les transactions
        // sont déjà sauvegardées ci-dessus, donc même si cette passe est lente, rien n'est perdu.
        if postImportDataChanged {
            let limit = (mode == .fullSync) ? 10_000 : 1_800
            let rulesLimit = (mode == .fullSync) ? 8_000 : 800
            let salaryLimit = (mode == .fullSync) ? 5_000 : 800
            let ctx = modelContext
            let pid = resolvedPid
            Task { @MainActor in
                removeGlobalDuplicateTransactions(modelContext: ctx, limit: limit, profileId: pid)
                AutoCategorizationRule.applyRulesToAllTransactions(context: ctx, fetchLimit: rulesLimit)
                SalaryDetection.applyRetroactiveSalaryDetection(
                    context: ctx,
                    fetchLimit: salaryLimit,
                    defaultsProfileId: UUID(uuidString: pid)
                )
                ctx.safeSave(origin: "EB post-import categorization")
                NotificationCenter.default.post(
                    name: Notification.Name("EnableBankingCategorizationDidUpdate"),
                    object: pid
                )
            }
        }

        if mode == .fullSync {
            onProgress?("Terminé", 1.0)
        }
        let completeness: ImportCompleteness = fetchFailures.isEmpty ? .complete : (fetchedPairs.isEmpty ? .failed : .partial)
        return .success((imported: importedSummaries, skipped: totalSkipped, completeness: completeness))
    }

    @MainActor
    static func syncAccountsAndTransactions(
        modelContext: ModelContext,
        profileId: String,
        forceHistory: Bool = false,
        onProgress: ((String, Double) -> Void)? = nil
    ) async -> Result<(imported: [ImportedTransactionSummary], skipped: Int), EnableBankingError> {
        await importAccountsAndTransactions(
            modelContext: modelContext,
            mode: .fullSync,
            profileId: profileId,
            forceHistory: forceHistory,
            onProgress: onProgress
        ).map { (imported: $0.imported, skipped: $0.skipped) }
    }

    /// Ce que la banque a réellement renvoyé pendant un import.
    enum ImportCompleteness {
        case complete   // tous les comptes ont répondu
        case partial    // au moins un compte en échec
        case failed     // aucune donnée récupérée
    }

    /// Récupère les transactions depuis l'API Enable Banking et les importe en base. Utilisé par le pull-to-refresh (Debug et Release).
    /// Premier chargement (base vide) : 2 ans d'historique. Ensuite : seulement les 2 derniers jours pour un refresh rapide.
    @MainActor
    static func refreshAndImportTransactions(modelContext: ModelContext, profileId: String) async -> (imported: [ImportedTransactionSummary], skipped: Int, completeness: ImportCompleteness) {
        switch await importAccountsAndTransactions(
            modelContext: modelContext,
            mode: .incrementalRefresh,
            profileId: profileId
        ) {
        case .success(let result):
            return (result.imported, result.skipped, result.completeness)
        case .failure:
            return ([], 0, .failed)
        }
    }

    @MainActor
    static func refreshLinkedAccountsBalances(modelContext: ModelContext, profileId: String? = nil) async {
        let ebAccounts = loadCachedAccounts(profileId: profileId)
        guard !ebAccounts.isEmpty else { return }
        let existingAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let accountMap: [String: Account] = existingAccounts.reduce(into: [:]) { dict, acc in
            if let fid = acc.finaryAccountId, !fid.isEmpty { dict[fid] = acc }
        }
        let results = await withTaskGroup(of: (String, Double?).self, returning: [(String, Double?)].self) { group in
            for eb in ebAccounts {
                group.addTask {
                    if case .success(let balances) = await fetchBalances(accountUid: eb.uid, profileId: profileId),
                       let amountStr = preferredBalanceAmount(from: balances),
                       let value = Double(amountStr) {
                        return (eb.uid, value)
                    }
                    return (eb.uid, nil)
                }
            }
            var res: [(String, Double?)] = []
            for await item in group { res.append(item) }
            return res
        }
        var didUpdate = false
        for (uid, newBal) in results {
            guard let bal = newBal, let account = accountMap[uid], account.balance != bal else { continue }
            account.balance = bal
            didUpdate = true
        }
        if didUpdate { modelContext.safeSave() }
    }

    /// Solde affiché d'un livret manuel : solde de référence + mouvements (versements − retraits) après la date de référence.
    static func computedBalanceForManualLivret(account: Account, modelContext: ModelContext, profileId ownerId: UUID? = nil) -> Double {
        let accountId = account.id
        let asOf = account.manualBalanceAsOfDate ?? .distantPast
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { tx in
                (tx.creditedToManualAccountId == accountId || tx.debitedFromManualAccountId == accountId)
                && tx.date >= asOf
            }
        )
        descriptor.sortBy = [SortDescriptor(\.date, order: .forward)]
        let linked = (try? modelContext.fetch(descriptor)) ?? []
        // Fallback : libellés vers/depuis livret (y compris « exclues des totaux » — le livret reflète le réel).
        var byLabelDesc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { tx in
            tx.date >= asOf
        })
        byLabelDesc.fetchLimit = 2000
        let byLabel = ((try? modelContext.fetch(byLabelDesc)) ?? []).filter { tx in
            let text = "\(tx.merchant) \(tx.note)"
            return Transaction.isLivretTransfer(text: text, profileId: ownerId)
        }
        var seen = Set(linked.map(\.id))
        var allTx: [Transaction] = linked
        for tx in byLabel where !seen.contains(tx.id) { allTx.append(tx); seen.insert(tx.id) }
        allTx.sort { $0.date < $1.date }
        let signedSum = allTx.reduce(0.0) { sum, tx in
            let signed: Double
            if tx.creditedToManualAccountId == accountId { signed = tx.amount }
            else if tx.debitedFromManualAccountId == accountId || tx.type == .income { signed = -tx.amount }
            else { signed = tx.amount }
            return sum + signed
        }
        return account.balance + signedSum
    }

    @MainActor
    static func syncManualLivretCredits(modelContext: ModelContext, targetLivretId: UUID? = nil, profileId ownerId: UUID? = nil) {
        let allAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let currentAccountIds = Set(allAccounts.filter { !$0.isSavings }.map(\.id))
        var didChange = false

        // On nettoie les anciens liens qui ne correspondraient plus aux patterns (ex: FDJ qui était passé avant correction)
        let linkedDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.creditedToManualAccountId != nil || t.debitedFromManualAccountId != nil
            }
        )
        let linkedTxs = (try? modelContext.fetch(linkedDescriptor)) ?? []
        for tx in linkedTxs {
            let text = "\(tx.merchant) \(tx.note)"
            if tx.creditedToManualAccountId != nil && !Transaction.isTransferToLivret(text: text, profileId: ownerId) {
                tx.creditedToManualAccountId = nil
                didChange = true
            }
            if tx.debitedFromManualAccountId != nil && !Transaction.isTransferFromLivret(text: text, profileId: ownerId) {
                tx.debitedFromManualAccountId = nil
                didChange = true
            }
        }

        if applyPendingLivretTransfers(
            modelContext: modelContext,
            currentAccountIds: currentAccountIds,
            targetLivretId: targetLivretId,
            profileId: ownerId
        ) {
            didChange = true
        }
        if didChange { modelContext.safeSave(origin: "syncManualLivretCredits") }
    }

    // MARK: - Transfer detection helpers

    private static func findManualLivret(in accounts: [Account], targetId: UUID? = nil) -> Account? {
        if let targetId = targetId {
            return accounts.first { $0.id == targetId && ($0.finaryAccountId ?? "").isEmpty && $0.isSavings && !$0.isHidden }
        }
        return accounts.first { acc in
            (acc.finaryAccountId ?? "").isEmpty && acc.isSavings && !acc.isHidden
                && (acc.name.lowercased().contains("livret") || acc.name.lowercased().contains("ldd") || acc.name.lowercased().contains("epargne"))
        }
    }

    /// Rattache au livret manuel les versements (et retraits) pas encore liés. Retourne `true` si un lien a été créé.
    /// Sans livret manuel, il n'y a rien à rattacher : on évite de lire toute la base.
    @discardableResult
    private static func applyPendingLivretTransfers(
        modelContext: ModelContext,
        currentAccountIds: Set<UUID>,
        targetLivretId: UUID? = nil,
        includingWithdrawals: Bool = true,
        profileId ownerId: UUID?
    ) -> Bool {
        let accounts = (try? modelContext.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        guard let livret = findManualLivret(in: accounts, targetId: targetLivretId) else { return false }

        var didChange = false
        let allTxs = (try? modelContext.fetch(FetchDescriptor<Transaction>())) ?? []
        for tx in allTxs {
            guard let accountId = tx.account?.id, currentAccountIds.contains(accountId) else { continue }
            if tx.type == .expense, tx.creditedToManualAccountId == nil,
               Transaction.isTransferToLivret(text: "\(tx.merchant) \(tx.note)", profileId: ownerId) {
                tx.creditedToManualAccountId = livret.id
                didChange = true
            } else if includingWithdrawals, tx.type == .income, tx.debitedFromManualAccountId == nil,
                      Transaction.isTransferFromLivret(text: "\(tx.merchant) \(tx.note)", profileId: ownerId) {
                tx.debitedFromManualAccountId = livret.id
                didChange = true
            }
        }
        return didChange
    }

    private static func applyTransferToManualLivretAIfNeeded(transaction: Transaction, linkedAccount: Account?, modelContext: ModelContext, targetLivretId: UUID? = nil, profileId ownerId: UUID?) {
        guard transaction.type == .expense,
              transaction.creditedToManualAccountId == nil,
              let fromAccount = linkedAccount,
              !fromAccount.isSavings else { return }
        let text = "\(transaction.merchant) \(transaction.note)"
        guard Transaction.isTransferToLivret(text: text, profileId: ownerId) else { return }
        let allAccounts = (try? modelContext.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        guard let livret = findManualLivret(in: allAccounts, targetId: targetLivretId) else { return }
        if let asOf = livret.manualBalanceAsOfDate, transaction.date < asOf {
            transaction.creditedToManualAccountId = livret.id
            return
        }
        transaction.creditedToManualAccountId = livret.id
    }

    // MARK: - Deduplication & merge

    private static func mergeDuplicateLinkedAccounts(modelContext: ModelContext, accountMap: [String: Account], linkedUids: Set<String>) {
        let allAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let staleLinked = allAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return false }
            return !linkedUids.contains(fid)
        }

        // Pour chaque ancien compte lié, trouver un nouveau compte qui le remplace
        // (même nom ou même type épargne/courant) et migrer les transactions.
        let keptAccounts = Array(accountMap.values)
        for stale in staleLinked {
            // Chercher un match par nom (insensible à la casse) d'abord, sinon par type
            let match = keptAccounts.first { $0.name.lowercased() == stale.name.lowercased() }
                ?? keptAccounts.first { $0.isSavings == stale.isSavings }
            guard let kept = match else { continue }
            for tx in Array(stale.transactions) {
                tx.account = kept
            }
            modelContext.delete(stale)
        }
    }

    /// Clé sans statut bancaire : BOOK vs PDNG sur la même opération créait deux entrées « différentes » avec l’ancienne logique.
    static func normalizedHeuristicDedupeKey(_ tx: Transaction) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: tx.date).timeIntervalSince1970
        let acc = tx.account?.id.uuidString ?? "none"
        let amt = String(format: "%.4f", tx.amount)
        let label = LabelNormalizer.normalizedForImportDedupe("\(tx.note)|\(tx.merchant)")
        return "\(acc)_\(day)_\(amt)_\(label)"
    }

    /// Même clé que `normalizedHeuristicDedupeKey` pour une opération en cours d’import (ex. Boursorama : ref vs id différents).
    private static func normalizedHeuristicDedupeKeyForImport(
        accountId: UUID,
        date: Date,
        amount: Double,
        note: String,
        merchant: String
    ) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date).timeIntervalSince1970
        let amt = String(format: "%.4f", amount)
        let label = LabelNormalizer.normalizedForImportDedupe("\(note)|\(merchant)")
        return "\(accountId.uuidString)_\(day)_\(amt)_\(label)"
    }

    /// Clé merchant-only pour import : même compte + jour + montant + merchant (partie avant « · »).
    /// Le `merchant` passé est déjà le résultat de `EBTransaction.merchantPart(from: label)`,
    /// donc c'est la partie avant « · » — identique pour les deux entrées MARCHAND de Boursorama.
    private static func merchantOnlyDedupeKeyForImport(
        accountId: UUID, date: Date, amount: Double, merchant: String
    ) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date).timeIntervalSince1970
        let amt = String(format: "%.2f", amount)
        let label = merchant.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(accountId.uuidString)_\(day)_\(amt)_\(label)"
    }

    /// Cherche un doublon cross-account (Boursorama carte ↔ courant) :
    /// même montant + libellé normalisé, avec ±1 jour de tolérance (Boursorama décale la date
    /// entre le compte carte et le compte courant).
    private static func findCrossAccountDuplicate(
        modelContext: ModelContext,
        date: Date,
        amount: Double,
        note: String,
        merchant: String,
        excludeAccountId: UUID
    ) -> Transaction? {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: date)
        // ±1 jour de tolérance pour Boursorama carte ↔ courant
        let windowStart = cal.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        let windowEnd = cal.date(byAdding: .day, value: 2, to: dayStart) ?? dayStart
        let amt2 = String(format: "%.2f", amount)
        // Utiliser uniquement la partie marchande (sans la référence) pour la comparaison cross-account.
        // Boursorama renvoie la même opération sur le compte courant ET le compte carte avec des
        // références différentes (ex: « 1234567 » vs « 2 CB*1234 ») — le merchantPart est identique.
        let candidateLabel = merchant.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidatePrefix = String(candidateLabel.prefix(40))

        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in t.date >= windowStart && t.date < windowEnd }
        )
        descriptor.fetchLimit = 500
        let candidates = (try? modelContext.fetch(descriptor)) ?? []

        for tx in candidates {
            guard tx.account?.id != excludeAccountId else { continue }
            let txAmt2 = String(format: "%.2f", tx.amount)
            guard txAmt2 == amt2 else { continue }
            let txLabel = tx.merchant.lowercased()
                .folding(options: .diacriticInsensitive, locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let txPrefix = String(txLabel.prefix(40))
            if txPrefix == candidatePrefix { return tx }
        }
        return nil
    }

    /// 2e passe : même jour + montant arrondi (2 déc.) + préfixe de libellé (Boursorama / pagination).
    private static func fuzzyDuplicateKey(_ tx: Transaction) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: tx.date).timeIntervalSince1970
        let acc = tx.account?.id.uuidString ?? "none"
        let amt = String(format: "%.2f", tx.amount)
        let short = LabelNormalizer.normalizedForImportDedupe("\(tx.note)|\(tx.merchant)")
        let prefix = String(short.prefix(100))
        return "\(acc)_\(day)_\(amt)_\(prefix)"
    }

    private static func removeDuplicateTransactions(modelContext: ModelContext, accountMap: [String: Account], profileId: String? = nil) {
        for (_, account) in accountMap {
            let list = account.transactions.sorted { $0.date > $1.date }
            var seenHeuristic: [String: Transaction] = [:]
            var seenFuzzy: [String: Transaction] = [:]
            let ownerId = profileId.flatMap(UUID.init(uuidString:))
            var toDelete: [Transaction] = []   // collecter d'abord pour appliquer le garde-fou
            for tx in list {
                let textToCheck = "\(tx.merchant) \(tx.note)"
                let isLivret = Transaction.isLivretTransfer(text: textToCheck, profileId: ownerId)

                let hKey = normalizedHeuristicDedupeKey(tx)
                if !isLivret, seenHeuristic[hKey] != nil {
                    toDelete.append(tx)
                    continue
                }
                seenHeuristic[hKey] = tx

                let fKey = fuzzyDuplicateKey(tx)
                if !isLivret, seenFuzzy[fKey] != nil {
                    toDelete.append(tx)
                    continue
                }
                seenFuzzy[fKey] = tx
                // Note : pas de passe merchant-only ici — trop risqué pour le même compte
                // (2 achats légitimes même jour/montant/vendeur seraient fusionnés à tort).
                // Le pass 5 de removeGlobalDuplicateTransactions gère les vrais doublons CB*
                // de façon ciblée (Boursorama entryReference vs CB*XXXX).
            }

            // 🛡️ Garde-fou anti-suppression massive : si la dédup veut supprimer une fraction
            // anormale des transactions du compte, c'est presque sûrement un bug → on ANNULE
            // pour ce compte et on alerte, plutôt que de vider l'historique.
            if isDeletionSuspicious(toDelete: toDelete.count, total: list.count) {
                AppLogger.data.error("removeDuplicateTransactions: suppression anormale BLOQUÉE pour « \(account.name) » (\(toDelete.count)/\(list.count))")
                SyncHealthStore.record(.massDeletionBlocked, detail: "« \(account.name) » : \(toDelete.count)/\(list.count)", profileId: profileId ?? ProfileStore.shared.activeProfile.id.uuidString)
                continue
            }
            for tx in toDelete { modelContext.delete(tx) }
        }
    }

    /// Vrai si une passe de suppression veut retirer une fraction anormale (> 50%) d'un ensemble
    /// significatif (≥ 8 transactions). Protège contre un bug de dédup qui viderait la base.
    private static func isDeletionSuspicious(toDelete: Int, total: Int) -> Bool {
        total >= 8 && toDelete * 2 > total
    }

    /// Nombre d'opérations récentes déjà vérifiées sans doublon, par base. La fin de synchro et l'écran qui l'a lancée
    /// demandent chacun une vérification : la seconde est inutile si rien n'a changé entre-temps.
    private static let duplicateFreeMemo = StoreMemo<ObjectIdentifier, Int>()

    static func removeGlobalDuplicateTransactions(modelContext: ModelContext, limit: Int = 10_000, profileId: String? = nil) {
        let ownerId = profileId.flatMap(UUID.init(uuidString:))
        let memoKey = ObjectIdentifier(modelContext.container)
        if let checked = duplicateFreeMemo.value(for: memoKey, in: modelContext), checked >= limit { return }
        var descriptor = FetchDescriptor<Transaction>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        let allTx = (try? modelContext.fetch(descriptor)) ?? []

        // Évite O(n) appels à `account.transactions.count` (fault SwiftData coûteux) dans les passes 3–4.
        var accountTxCountCache: [UUID: Int] = [:]
        func cachedTotalTxCount(for account: Account?) -> Int {
            guard let account else { return 0 }
            let id = account.id
            if let hit = accountTxCountCache[id] { return hit }
            let n = account.transactions.count
            accountTxCountCache[id] = n
            return n
        }

        var toDelete = Set<UUID>()

        // 1) Dedup par finaryTransactionId exact
        var byImportId: [String: Transaction] = [:]
        for tx in allTx {
            guard let fid = tx.finaryTransactionId, !fid.isEmpty else { continue }
            if byImportId[fid] != nil {
                toDelete.insert(tx.id)
            } else {
                byImportId[fid] = tx
            }
        }

        // 2) Dedup heuristique (même compte + jour + montant + libellé)
        let remaining = allTx.filter { !toDelete.contains($0.id) }
        var seenHeuristic: [String: Transaction] = [:]
        for tx in remaining {
            let textToCheck = "\(tx.merchant) \(tx.note)"
            let isLivret = Transaction.isLivretTransfer(text: textToCheck, profileId: ownerId)
            
            let key = normalizedHeuristicDedupeKey(tx)
            if !isLivret, seenHeuristic[key] != nil {
                toDelete.insert(tx.id)
            } else {
                seenHeuristic[key] = tx
            }
        }

        // 3) Dedup par référence bancaire cross-account (Boursorama carte ↔ courant)
        //    Le finaryTransactionId a le format "eb_{accountUid}_{transactionRef}".
        //    Deux comptes peuvent avoir la même transactionRef (suffixe "avis-xxx") avec ±1 jour de décalage.
        //    On garde la transaction liée au compte qui a le plus de transactions (= le compte « actif »).
        let afterHeuristic = allTx.filter { !toDelete.contains($0.id) }
        var seenBankRef: [String: Transaction] = [:]
        for tx in afterHeuristic {
            let textToCheck = "\(tx.merchant) \(tx.note)"
            let isLivret = Transaction.isLivretTransfer(text: textToCheck, profileId: ownerId)
            guard !isLivret else { continue }
            
            guard let fid = tx.finaryTransactionId else { continue }
            let parts = fid.components(separatedBy: "_")
            guard parts.count >= 3 else { continue }
            let ref = parts.dropFirst(2).joined(separator: "_")
            guard !ref.isEmpty else { continue }
            if let existing = seenBankRef[ref] {
                let existingCount = cachedTotalTxCount(for: existing.account)
                let newCount = cachedTotalTxCount(for: tx.account)
                if newCount > existingCount {
                    toDelete.insert(existing.id)
                    seenBankRef[ref] = tx
                } else {
                    toDelete.insert(tx.id)
                }
            } else {
                seenBankRef[ref] = tx
            }
        }

        // 4) Dedup cross-account : même jour + montant + libellé, même si le compte diffère
        //    (cas Boursorama : re-auth → nouveau UID → nouveau Account → doublons sur deux comptes).
        //    On garde la transaction liée au compte qui a le plus de transactions (= le compte « actif »).
        let stillRemaining = allTx.filter { !toDelete.contains($0.id) }
        var seenCrossAccount: [String: Transaction] = [:]
        for tx in stillRemaining {
            let textToCheck = "\(tx.merchant) \(tx.note)"
            let isLivret = Transaction.isLivretTransfer(text: textToCheck, profileId: ownerId)
            guard !isLivret else { continue }

            let key = crossAccountDedupeKey(tx)
            if let existing = seenCrossAccount[key] {
                let existingCount = cachedTotalTxCount(for: existing.account)
                let newCount = cachedTotalTxCount(for: tx.account)
                if newCount > existingCount {
                    toDelete.insert(existing.id)
                    seenCrossAccount[key] = tx
                } else {
                    toDelete.insert(tx.id)
                }
            } else {
                seenCrossAccount[key] = tx
            }
        }

        // 5) Dedup Boursorama same-account : même compte + jour + montant + merchantPart(note),
        //    UNIQUEMENT si l'un des candidats a « CB*\d+ » dans sa note (ref carte Boursorama).
        //    Cible le cas MARCHAND : même opération envoyée 2× avec refs différentes
        //    (« MARCHAND · 1234567 » vs « MARCHAND · 2 CB*1234 »).
        //    On ne supprime que si le CB* est présent → évite les faux positifs (2 achats légitimes
        //    même montant même jour).
        let afterCross = allTx.filter { !toDelete.contains($0.id) }
        var groupedByAccDateAmt: [String: [Transaction]] = [:]
        for tx in afterCross {
            let acc = tx.account?.id.uuidString ?? "none"
            let day = Calendar.current.startOfDay(for: tx.date).timeIntervalSince1970
            let amt = String(format: "%.2f", tx.amount)
            let key = "\(acc)_\(day)_\(amt)"
            groupedByAccDateAmt[key, default: []].append(tx)
        }
        let cbRegex = try? NSRegularExpression(pattern: "cb\\*\\S+", options: .caseInsensitive)
        for (_, group) in groupedByAccDateAmt where group.count >= 2 {
            // Comparer par merchantPart(note) : « MARCHAND · 1234567 » et « MARCHAND · 2 CB*1234 »
            // donnent tous les deux « MARCHAND ».
            let byCore: [String: [Transaction]] = Dictionary(grouping: group) { tx in
                EBTransaction.merchantPart(from: tx.note).lowercased()
                    .folding(options: .diacriticInsensitive, locale: .current)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            for (_, sameCore) in byCore where sameCore.count >= 2 {
                // Vérifier qu'au moins l'un a CB* (signal Boursorama)
                let hasCB: (Transaction) -> Bool = { tx in
                    guard let r = cbRegex else { return false }
                    let n = tx.note as NSString
                    return r.firstMatch(in: tx.note, range: NSRange(location: 0, length: n.length)) != nil
                }
                guard sameCore.contains(where: { hasCB($0) }) else { continue }
                // Garder la première importée (finaryTransactionId le plus "court"/simple),
                // supprimer celles avec CB* en priorité.
                let sorted = sameCore.sorted { a, b in
                    let aCB = hasCB(a); let bCB = hasCB(b)
                    if aCB != bCB { return !aCB } // non-CB en premier
                    return (a.finaryTransactionId ?? "") < (b.finaryTransactionId ?? "")
                }
                for dup in sorted.dropFirst() {
                    toDelete.insert(dup.id)
                }
            }
        }

        if toDelete.isEmpty {
            duplicateFreeMemo.store(limit, for: memoKey, in: modelContext)
            return
        }

        // 🛡️ Garde-fou anti-suppression massive : ne jamais vider la base à cause d'un bug de dédup.
        if isDeletionSuspicious(toDelete: toDelete.count, total: allTx.count) {
            AppLogger.data.error("removeGlobalDuplicateTransactions: suppression anormale BLOQUÉE (\(toDelete.count)/\(allTx.count))")
            SyncHealthStore.record(.massDeletionBlocked, detail: "\(toDelete.count)/\(allTx.count) transactions", profileId: profileId ?? ProfileStore.shared.activeProfile.id.uuidString)
            return
        }

        for tx in allTx where toDelete.contains(tx.id) {
            modelContext.delete(tx)
        }
    }

    /// Clé de dedup indépendante du compte : jour + montant + libellé normalisé.
    /// Permet de détecter les doublons créés par un changement d'UID Enable Banking (re-auth Boursorama)
    /// ou par Boursorama qui envoie la même opération via le compte courant ET le compte carte
    /// (le compte courant ajoute « CB*XXXX » et change les numéros de référence trailing).
    static func crossAccountDedupeKey(_ tx: Transaction) -> String {
        let cal = Calendar.current
        let day = cal.startOfDay(for: tx.date).timeIntervalSince1970
        let amt = String(format: "%.2f", tx.amount)
        let type = tx.type.rawValue
        // Utiliser uniquement le merchant (partie avant « · ») pour la clé cross-account.
        // Boursorama renvoie la même opération sur le compte courant ET le compte carte
        // avec des références différentes dans la note (ex: « 1234567 » vs « 2 CB*1234 »),
        // mais le merchant est identique sur les deux comptes.
        let label = tx.merchant.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Préfixe 40 car. pour couvrir « carte dd/mm/yy marchand » (≥ 30 car. habituellement).
        let prefix = String(label.prefix(40))
        return "\(day)_\(amt)_\(type)_\(prefix)"
    }

    // MARK: - Diagnostics doublons (réglages)

    /// Rapport texte : groupes de transactions considérées comme doublons (mêmes clés que l’import / `removeDuplicateTransactions`).
    @MainActor
    static func boursoramaDuplicateClustersReport(modelContext: ModelContext) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .short
        df.timeStyle = .none

        let (ebDiagAccounts, matchedBoursoramaName) = BankingSyncDiagnostics.enableBankingAccountsForDiagnostics()
        let ebUids = Set(ebDiagAccounts.map(\.uid))

        guard !ebUids.isEmpty else {
            return "Aucun compte Enable Banking en cache."
        }

        let localAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let boursoramaLocals = localAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return false }
            return ebUids.contains(fid)
        }

        guard !boursoramaLocals.isEmpty else {
            return "Aucun compte local lié aux UID Enable Banking en cache (\(ebUids.count) uid(s)). Vérifiez la connexion banque."
        }

        var lines: [String] = []
        lines.append("Analyse des doublons (logique = import + nettoyage post-sync).")
        if !matchedBoursoramaName {
            lines.append("Comptes analysés : tous les comptes EB en cache (\(ebDiagAccounts.count)) — aucun nom/IBAN ne contenait « Boursorama ».")
        } else {
            lines.append("Comptes analysés : libellés type Boursorama (\(ebDiagAccounts.count)).")
        }
        lines.append("")

        for account in boursoramaLocals {
            let txs = account.transactions.sorted { $0.date > $1.date }
            lines.append("―― \(account.name) — \(txs.count) tx — uid \(account.finaryAccountId ?? "?") ――")

            // 1) Même finaryTransactionId (doublon exact côté import)
            var byImport: [String: [Transaction]] = [:]
            for tx in txs {
                guard let fid = tx.finaryTransactionId, !fid.isEmpty else { continue }
                byImport[fid, default: []].append(tx)
            }
            let dupImport = byImport.filter { $0.value.count > 1 }
            if dupImport.isEmpty {
                lines.append("  [finaryTransactionId dupliqué] aucun")
            } else {
                lines.append("  [finaryTransactionId dupliqué] \(dupImport.count) groupe(s)")
                for (importId, group) in dupImport.sorted(by: { $0.key < $1.key }).prefix(10) {
                    lines.append("    \(importId)")
                    lines.append("      ×\(group.count)")
                    for tx in group.prefix(4) {
                        lines.append("      · \(df.string(from: tx.date))  \(String(format: "%.2f", tx.amount))  \(String(tx.note.prefix(50)))")
                    }
                }
            }

            // 2) Même clé heuristique (jour + montant 4 déc. + libellé) — souvent 2 importIds différents
            var byHeur: [String: [Transaction]] = [:]
            for tx in txs {
                byHeur[normalizedHeuristicDedupeKey(tx), default: []].append(tx)
            }
            let dupHeur = byHeur.filter { $0.value.count > 1 }
            if dupHeur.isEmpty {
                lines.append("  [clé heuristique] aucun groupe")
            } else {
                lines.append("  [clé heuristique] \(dupHeur.count) groupe(s) — si 2+ lignes, doublon logique")
                for (_, group) in dupHeur.sorted(by: { $0.value.count > $1.value.count }).prefix(12) {
                    let distinctImports = Set(group.compactMap { $0.finaryTransactionId }.filter { !$0.isEmpty })
                    lines.append("    ×\(group.count)  importIds distincts: \(distinctImports.count)  \(df.string(from: group[0].date))  \(String(format: "%.2f", group[0].amount))")
                    for tx in group.prefix(5) {
                        let iid = (tx.finaryTransactionId ?? "∅").prefix(36)
                        lines.append("      · \(iid)  \(String(tx.note.prefix(44)))")
                    }
                }
            }

            // 3) Même clé fuzzy (2 déc. + préfixe 100 car.) — 2e passe
            var byFuzz: [String: [Transaction]] = [:]
            for tx in txs {
                byFuzz[fuzzyDuplicateKey(tx), default: []].append(tx)
            }
            let dupFuzz = byFuzz.filter { $0.value.count > 1 }
            let fuzzyExtra = dupFuzz.filter { _, group in
                Set(group.map { normalizedHeuristicDedupeKey($0) }).count > 1
            }
            if dupFuzz.isEmpty {
                lines.append("  [clé fuzzy] aucun groupe")
            } else {
                lines.append("  [clé fuzzy] \(dupFuzz.count) groupe(s) dont \(fuzzyExtra.count) avec libellés/heuristiques différents")
                for (_, group) in fuzzyExtra.sorted(by: { $0.value.count > $1.value.count }).prefix(8) {
                    lines.append("    ×\(group.count)  \(df.string(from: group[0].date))  \(String(format: "%.2f", group[0].amount))")
                    for tx in group.prefix(4) {
                        lines.append("      · \(String(tx.note.prefix(50)))")
                    }
                }
            }

            lines.append("")
        }

        lines.append("—")
        lines.append("Indice : si « heuristique » ou « fuzzy » montre des paires avec 2 importIds, l’API a renvoyé 2 identifiants pour la même opération (ref vs id, statut BOOK/PDNG, etc.).")
        return lines.joined(separator: "\n")
    }
}

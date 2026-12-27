import Foundation
import SwiftData

/// Diagnostics pour comparer transactions API Enable Banking (Boursorama) et base locale, et snapshots au début d’import.
@MainActor
enum BankingSyncDiagnostics {

    static let snapshotMaxCount = 12

    struct ImportSnapshot: Codable, Identifiable {
        var id: String { "\(recordedAt.timeIntervalSince1970)_\(accountUid)" }
        var recordedAt: Date
        var accountUid: String
        var accountName: String?
        var profileName: String
        var apiRawCount: Int
        var apiDedupedCount: Int
        var localImportIdCount: Int
        var sampleApiStableIds: [String]
    }

    private static var snapshotKey: String {
        ProfileStore.defaultsKey("boursoramaImportDebugSnapshots")
    }

    /// Détecte un compte Boursorama à partir du nom / IBAN en cache Enable Banking.
    static func isBoursoramaAccount(_ eb: EBAccount) -> Bool {
        let blob = "\(eb.name ?? "") \(eb.iban ?? "")"
            .folding(options: .diacriticInsensitive, locale: .current)
            .lowercased()
        if blob.contains("bourso") || blob.contains("boursorama") { return true }
        return false
    }

    /// Comptes EB pour les outils debug : d’abord ceux qui ressemblent à Boursorama ; sinon **tous** les comptes en cache (souvent « Compte courant », IBAN seul, etc.).
    static func enableBankingAccountsForDiagnostics() -> (accounts: [EBAccount], matchedBoursoramaName: Bool) {
        let all = EnableBankingService.loadCachedAccounts()
        let bourso = all.filter { isBoursoramaAccount($0) }
        if !bourso.isEmpty {
            return (bourso, true)
        }
        return (all, false)
    }

    /// Même logique que `dedupeIncomingEBTransactions` dans `EnableBankingSyncService` (clés `stableExternalId`).
    static func dedupeStableIds(_ txs: [EBTransaction], accountUid: String) -> [EBTransaction] {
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

    /// Enregistré **au début** du traitement d’un lot (après fetch + dédup entrée), avant la boucle d’import.
    static func recordImportSnapshotIfBoursorama(
        eb: EBAccount,
        linkedAccount: Account,
        rawTxs: [EBTransaction],
        dedupedTxs: [EBTransaction]
    ) {
        let localWithId = linkedAccount.transactions.filter { ($0.finaryTransactionId ?? "").isEmpty == false }
        let snap = ImportSnapshot(
            recordedAt: Date(),
            accountUid: eb.uid,
            accountName: eb.name,
            profileName: ProfileStore.shared.activeProfile.name,
            apiRawCount: rawTxs.count,
            apiDedupedCount: dedupedTxs.count,
            localImportIdCount: localWithId.count,
            sampleApiStableIds: dedupedTxs.prefix(12).map { $0.stableExternalId(accountUid: eb.uid) }
        )
        var list = loadSnapshots()
        list.insert(snap, at: 0)
        if list.count > snapshotMaxCount { list = Array(list.prefix(snapshotMaxCount)) }
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: snapshotKey)
        }
    }

    static func loadSnapshots() -> [ImportSnapshot] {
        guard let data = UserDefaults.standard.data(forKey: snapshotKey),
              let list = try? JSONDecoder().decode([ImportSnapshot].self, from: data) else { return [] }
        return list
    }

    static func clearSnapshots() {
        UserDefaults.standard.removeObject(forKey: snapshotKey)
    }

    // MARK: - Rapport complet exportable

    /// Génère un rapport exhaustif pour diagnostiquer les doublons : comptes, clés de dédup, transactions suspectes.
    static func generateFullReport(modelContext: ModelContext) async -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateStyle = .short
        df.timeStyle = .short

        let dfDay = DateFormatter()
        dfDay.locale = Locale(identifier: "fr_FR")
        dfDay.dateStyle = .short
        dfDay.timeStyle = .none

        var lines: [String] = []
        lines.append("═══ RAPPORT DEBUG DOUBLONS ═══")
        lines.append("Date : \(df.string(from: Date()))")
        lines.append("Profil : \(ProfileStore.shared.activeProfile.name)")
        lines.append("Profile ID : \(ProfileStore.shared.activeProfile.id.uuidString)")
        lines.append("")

        // --- 1. Comptes Enable Banking en cache ---
        lines.append("── 1. COMPTES ENABLE BANKING (cache Keychain) ──")
        let allEB = EnableBankingService.loadCachedAccounts()
        if allEB.isEmpty {
            lines.append("Aucun compte EB en cache.")
        } else {
            for eb in allEB {
                lines.append("  uid: \(eb.uid)")
                lines.append("  nom: \(eb.name ?? "(nil)")")
                lines.append("  iban: \(eb.iban ?? "(nil)")")
                lines.append("  type: \(eb.cashAccountType ?? "(nil)")")
                lines.append("  ---")
            }
        }
        lines.append("hasSession: \(EnableBankingService.hasSession)")
        lines.append("")

        // --- 2. Comptes locaux (SwiftData) ---
        lines.append("── 2. COMPTES LOCAUX (SwiftData) ──")
        let allAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        for acc in allAccounts {
            let fid = acc.finaryAccountId ?? "(nil)"
            let txCount = acc.transactions.count
            let withImportId = acc.transactions.filter { ($0.finaryTransactionId ?? "").isEmpty == false }.count
            let hidden = acc.isHidden ? " [HIDDEN]" : ""
            let savings = acc.isSavings ? " [EPARGNE]" : ""
            lines.append("  \(acc.name)\(hidden)\(savings)")
            lines.append("    id: \(acc.id.uuidString)")
            lines.append("    finaryAccountId (EB uid): \(fid)")
            lines.append("    balance: \(String(format: "%.2f", acc.balance))")
            lines.append("    transactions: \(txCount) (dont \(withImportId) avec importId)")
            lines.append("    ---")
        }
        lines.append("")

        // --- 3. Mapping EB ↔ local ---
        lines.append("── 3. MAPPING EB ↔ LOCAL ──")
        for eb in allEB {
            let locals = allAccounts.filter { $0.finaryAccountId == eb.uid }
            if locals.isEmpty {
                lines.append("  EB \(eb.uid) (\(eb.name ?? "?")) → AUCUN compte local ⚠️")
            } else {
                for acc in locals {
                    lines.append("  EB \(eb.uid) (\(eb.name ?? "?")) → \(acc.name) (\(acc.id.uuidString.prefix(8))…)")
                }
            }
        }
        // Comptes locaux avec un finaryAccountId qui n'est dans aucun EB
        let ebUids = Set(allEB.map(\.uid))
        let orphanAccounts = allAccounts.filter { acc in
            guard let fid = acc.finaryAccountId, !fid.isEmpty else { return false }
            return !ebUids.contains(fid)
        }
        if !orphanAccounts.isEmpty {
            lines.append("  ⚠️ Comptes locaux orphelins (UID pas dans le cache EB) :")
            for acc in orphanAccounts {
                lines.append("    \(acc.name) finaryAccountId=\(acc.finaryAccountId ?? "") txs=\(acc.transactions.count)")
            }
        }
        lines.append("")

        // --- 4. Analyse doublons détaillée ---
        lines.append("── 4. ANALYSE DOUBLONS (transactions locales) ──")
        var allTxDescriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        allTxDescriptor.fetchLimit = 10_000
        let allTx = (try? modelContext.fetch(allTxDescriptor)) ?? []
        lines.append("Total transactions en base : \(allTx.count)")
        lines.append("")

        // 4a) Doublons par finaryTransactionId exact
        var byImportId: [String: [Transaction]] = [:]
        for tx in allTx {
            guard let fid = tx.finaryTransactionId, !fid.isEmpty else { continue }
            byImportId[fid, default: []].append(tx)
        }
        let dupImport = byImportId.filter { $0.value.count > 1 }
        lines.append("  4a) finaryTransactionId dupliqué : \(dupImport.count) groupe(s)")
        for (importId, group) in dupImport.sorted(by: { $0.value[0].date > $1.value[0].date }).prefix(15) {
            let accounts = Set(group.compactMap { $0.account?.name ?? "∅" })
            lines.append("    importId: \(importId)")
            lines.append("    comptes: \(accounts.joined(separator: ", "))")
            for tx in group {
                lines.append("      \(dfDay.string(from: tx.date)) | \(String(format: "%+.2f", tx.amount)) | \(tx.note.prefix(60)) | acc=\(tx.account?.name ?? "∅")")
            }
        }
        lines.append("")

        // 4b) Doublons par clé heuristique (même compte + jour + montant 4 déc. + libellé)
        var byHeur: [String: [Transaction]] = [:]
        for tx in allTx {
            let key = EnableBankingService.normalizedHeuristicDedupeKey(tx)
            byHeur[key, default: []].append(tx)
        }
        let dupHeur = byHeur.filter { $0.value.count > 1 }
        lines.append("  4b) Clé heuristique dupliquée : \(dupHeur.count) groupe(s)")
        for (key, group) in dupHeur.sorted(by: { $0.value.count > $1.value.count }).prefix(20) {
            let distinctImports = Set(group.compactMap { $0.finaryTransactionId }.filter { !$0.isEmpty })
            lines.append("    heuristicKey: \(key.prefix(120))")
            lines.append("    ×\(group.count) | importIds distincts: \(distinctImports.count)")
            for tx in group.prefix(5) {
                let iid = tx.finaryTransactionId ?? "∅"
                lines.append("      \(dfDay.string(from: tx.date)) | \(String(format: "%+.2f", tx.amount)) | importId=\(iid.prefix(50)) | \(tx.note.prefix(50))")
            }
        }
        lines.append("")

        // 4c) Doublons cross-account (même jour + montant + libellé, comptes différents)
        var byCross: [String: [Transaction]] = [:]
        for tx in allTx {
            let key = EnableBankingService.crossAccountDedupeKey(tx)
            byCross[key, default: []].append(tx)
        }
        let dupCross = byCross.filter { group in
            guard group.value.count > 1 else { return false }
            return Set(group.value.compactMap { $0.account?.id }).count > 1
        }
        lines.append("  4c) Cross-account (comptes différents, même opération) : \(dupCross.count) groupe(s)")
        for (key, group) in dupCross.sorted(by: { $0.value.count > $1.value.count }).prefix(20) {
            let accounts = Set(group.compactMap { $0.account?.name ?? "∅" })
            lines.append("    crossKey: \(key.prefix(120))")
            lines.append("    ×\(group.count) | comptes: \(accounts.joined(separator: ", "))")
            for tx in group.prefix(6) {
                let accName = tx.account?.name ?? "∅"
                let iid = tx.finaryTransactionId ?? "∅"
                lines.append("      \(dfDay.string(from: tx.date)) | \(String(format: "%+.2f", tx.amount)) | \(accName) | importId=\(iid.prefix(50))")
            }
        }
        lines.append("")

        // --- 5. Échantillon de transactions récentes avec toutes leurs clés ---
        lines.append("── 5. ÉCHANTILLON TRANSACTIONS RÉCENTES (30 dernières) ──")
        let recentTx = allTx.prefix(30)
        for tx in recentTx {
            let accName = tx.account?.name ?? "∅"
            let iid = tx.finaryTransactionId ?? "∅"
            lines.append("  \(dfDay.string(from: tx.date)) | \(String(format: "%+.2f", tx.amount)) | \(tx.note.prefix(50))")
            lines.append("    compte: \(accName) | importId: \(iid)")
            lines.append("    heuristicKey: \(EnableBankingService.normalizedHeuristicDedupeKey(tx).prefix(100))")
            lines.append("    crossKey: \(EnableBankingService.crossAccountDedupeKey(tx).prefix(100))")
            lines.append("    isHidden: \(tx.isHidden) | status: \(tx.bankTransactionStatus ?? "nil")")
        }
        lines.append("")

        // --- 6. Comparaison API ↔ local ---
        lines.append("── 6. COMPARAISON API ↔ LOCAL (90 jours) ──")
        let apiCompare = await compareBoursoramaVersusLocal(modelContext: modelContext)
        lines.append(apiCompare)
        lines.append("")

        // --- 7. Snapshots d'import ---
        lines.append("── 7. SNAPSHOTS D'IMPORT ──")
        let snaps = loadSnapshots()
        if snaps.isEmpty {
            lines.append("Aucun snapshot enregistré.")
        } else {
            for snap in snaps {
                lines.append("  \(df.string(from: snap.recordedAt)) · \(snap.profileName) · \(snap.accountName ?? snap.accountUid)")
                lines.append("    API brut: \(snap.apiRawCount) → dédup: \(snap.apiDedupedCount) · local importId: \(snap.localImportIdCount)")
                if !snap.sampleApiStableIds.isEmpty {
                    lines.append("    sample IDs: \(snap.sampleApiStableIds.prefix(3).joined(separator: " | "))")
                }
            }
        }

        lines.append("")
        lines.append("═══ FIN DU RAPPORT ═══")
        return lines.joined(separator: "\n")
    }

    /// Comparaison à la demande : fenêtre 90 jours API vs transactions locales avec `finaryTransactionId`.
    static func compareBoursoramaVersusLocal(modelContext: ModelContext) async -> String {
        let (ebAccounts, matchedName) = enableBankingAccountsForDiagnostics()
        guard !ebAccounts.isEmpty else {
            return "Aucun compte Enable Banking en cache."
        }
        let localAccounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        let since = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? Date()
        let sinceStr = DateFormatter.localizedString(from: since, dateStyle: .short, timeStyle: .none)
        var lines: [String] = []
        lines.append("Fenêtre API : depuis \(sinceStr) (90 jours)")
        if !matchedName {
            lines.append("Note : aucun nom/IBAN ne contenait « Boursorama » — analyse de tous les comptes EB en cache (\(ebAccounts.count)).")
        }
        lines.append("")

        for eb in ebAccounts {
            lines.append("―― \(eb.name ?? eb.uid) ――")
            guard let acc = localAccounts.first(where: { $0.finaryAccountId == eb.uid }) else {
                lines.append("  Aucun compte local avec finaryAccountId = uid.")
                lines.append("")
                continue
            }
            let localTxs = acc.transactions.filter { tx in
                guard (tx.finaryTransactionId ?? "").isEmpty == false else { return false }
                return tx.date >= since
            }
            let localIds = Set(localTxs.compactMap { $0.finaryTransactionId })

            switch await EnableBankingService.fetchTransactions(accountUid: eb.uid, dateFrom: since, dateTo: nil) {
            case .failure(let e):
                lines.append("  Erreur API : \(e.localizedDescription)")
            case .success(let apiRaw):
                let apiDeduped = dedupeStableIds(apiRaw, accountUid: eb.uid)
                let apiIds = Set(apiDeduped.map { $0.stableExternalId(accountUid: eb.uid) })
                let onlyApi = apiIds.subtracting(localIds)
                let onlyLocal = localIds.subtracting(apiIds)
                lines.append("  API brut : \(apiRaw.count) · après dédup entrée : \(apiDeduped.count)")
                lines.append("  Locaux (90j, avec importId) : \(localTxs.count) · distinct importId : \(localIds.count)")
                lines.append("  Dans API mais pas en local : \(onlyApi.count)")
                lines.append("  En local mais pas dans API (90j) : \(onlyLocal.count)")
                if !onlyApi.isEmpty {
                    lines.append("  Exemples API seules :")
                    for id in onlyApi.prefix(10) {
                        lines.append("    \(id)")
                    }
                }
                if !onlyLocal.isEmpty {
                    lines.append("  Exemples local seules :")
                    for id in onlyLocal.prefix(10) {
                        lines.append("    \(id)")
                    }
                }
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

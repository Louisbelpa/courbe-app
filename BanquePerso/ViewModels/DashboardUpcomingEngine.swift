import Foundation
import SwiftData

/// Résultat du calcul transactions à venir + clés passées.
struct UpcomingAndPastKeysResult {
    var upcoming: [Transaction] = []
    var pastKeys: Set<String> = []
    /// Texte de diagnostics (debug) pour DiagnosticView.
    var debugInfoText: String = ""
}

/// Calcule la liste des transactions à venir (PDNG/OTHR) et le jeu de clés passées.
///
/// Extrait de `DashboardViewModel.fetchUpcomingAndPastKeys` pour isoler cette
/// logique complexe (~300 lignes) dans un moteur sans état, testable indépendamment.
enum DashboardUpcomingEngine {

    static func compute(
        context: ModelContext,
        currentAccountIds: Set<UUID>,
        profileId: UUID?
    ) -> UpcomingAndPastKeysResult {

        // PDNG (ex. Boursorama) + OTHR (ex. CIC) : opérations non encore comptabilisées côté banque.
        var pendingDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                !t.isHidden
                    && (t.bankTransactionStatus == "PDNG" || t.bankTransactionStatus == "OTHR")
            },
            sortBy: [SortDescriptor(\.date, order: .forward)]
        )
        pendingDescriptor.fetchLimit = 500
        let pendingFetched = (try? context.fetch(pendingDescriptor)) ?? []
        guard let firstPending = pendingFetched.first, let lastPending = pendingFetched.last else {
            return UpcomingAndPastKeysResult(debugInfoText: "Debug \"Transactions à venir\":\npendingFetched=0")
        }

        // Le rapprochement en attente ↔ comptabilisée ne regarde qu'à ±7 jours : inutile de lire au-delà.
        let matchWindowStart = Calendar.current.date(byAdding: .day, value: -8, to: firstPending.date) ?? .distantPast
        let matchWindowEnd = Calendar.current.date(byAdding: .day, value: 9, to: lastPending.date) ?? .distantFuture

        // IMPORTANT :
        // Les "transactions à venir" (PDNG/OTHR) ne doivent pas alimenter les clés "passées",
        // sinon elles s'excluent elles-mêmes (case observée: upcoming=0 avec pastKeyExcluded=1).
        var pastDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                !t.isHidden
                && t.bankTransactionStatus != "PDNG"
                && t.bankTransactionStatus != "OTHR"
                && t.date >= matchWindowStart && t.date < matchWindowEnd
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        pastDescriptor.fetchLimit = 3000
        let past = (try? context.fetch(pastDescriptor)) ?? []

        let cal = Calendar.current
        // Cache normalizedLabelKey pour éviter regex/folding redondants.
        var labelKeyCache: [String: String] = [:]
        func cachedLabelKey(for title: String) -> String {
            if let cached = labelKeyCache[title] { return cached }
            // Pour certains libellés EB : "CARREFOUR\PARIS\ FR" → on garde la partie avant le premier '\'.
            let coreTitle: String = {
                guard title.contains("\\") else { return title }
                return title.components(separatedBy: "\\").first ?? title
            }()
            let key = LabelNormalizer.normalizedKeyForDeduplication(coreTitle)
            labelKeyCache[title] = key
            return key
        }

        func stableKey(acc: UUID, day: Date, amount: Double, label: String) -> String {
            "\(acc.uuidString)_\(day.timeIntervalSince1970)_\(String(format: "%.2f", amount))_\(label)"
        }

        var allPastKeys = Set<String>()
        var currentPastKeys = Set<String>()
        for tx in past {
            guard let acc = tx.account else { continue }
            let day = cal.startOfDay(for: tx.date)
            let lk = cachedLabelKey(for: tx.listDisplayTitle)
            let key = stableKey(acc: acc.id, day: day, amount: tx.amount, label: lk)
            allPastKeys.insert(key)
            if currentAccountIds.contains(acc.id) {
                currentPastKeys.insert(key)
            }
        }

        // Index des opérations déjà comptabilisées pour supprimer les pending réglés.
        struct BookedIndexKey: Hashable {
            let accountId: UUID
            let type: TransactionType
            let amount2: String
        }
        struct BookedCrossKey: Hashable {
            let type: TransactionType
            let amount2: String
        }

        let bookedByKey: [BookedIndexKey: [Transaction]] = {
            var dict: [BookedIndexKey: [Transaction]] = [:]
            for tx in past {
                guard let acc = tx.account else { continue }
                let status = (tx.bankTransactionStatus ?? "").uppercased()
                guard status != "PDNG" && status != "OTHR" else { continue }
                let key = BookedIndexKey(
                    accountId: acc.id,
                    type: tx.type,
                    amount2: String(format: "%.2f", tx.amount)
                )
                dict[key, default: []].append(tx)
            }
            return dict
        }()

        // Index cross-account pour Boursorama (pending carte → BOOK courant).
        let bookedCrossByKey: [BookedCrossKey: [Transaction]] = {
            var dict: [BookedCrossKey: [Transaction]] = [:]
            for tx in past {
                guard let acc = tx.account else { continue }
                guard currentAccountIds.contains(acc.id) else { continue }
                let status = (tx.bankTransactionStatus ?? "").uppercased()
                guard status != "PDNG" && status != "OTHR" else { continue }
                let key = BookedCrossKey(type: tx.type, amount2: String(format: "%.2f", tx.amount))
                dict[key, default: []].append(tx)
            }
            return dict
        }()

        // Fallback diagnostics : autres comptes comptabilisés hors scope.
        let bookedAnyByKey: [BookedCrossKey: [Transaction]] = {
            var dict: [BookedCrossKey: [Transaction]] = [:]
            for tx in past {
                let status = (tx.bankTransactionStatus ?? "").uppercased()
                guard status != "PDNG" && status != "OTHR" else { continue }
                let key = BookedCrossKey(type: tx.type, amount2: String(format: "%.2f", tx.amount))
                dict[key, default: []].append(tx)
            }
            return dict
        }()

        func tokenSet(_ label: String) -> Set<String> {
            Set(label.split(separator: " ").map(String.init).filter { $0.count >= 3 })
        }

        func merchantCoreTokensForMerge(_ s: String) -> Set<String> {
            let cleaned = s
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

        func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
            guard !a.isEmpty, !b.isEmpty else { return 0 }
            let uni = a.union(b).count
            guard uni != 0 else { return 0 }
            return Double(a.intersection(b).count) / Double(uni)
        }

        func hasStrongCommonMerchantToken(_ a: Set<String>, _ b: Set<String>) -> Bool {
            let stopwords: Set<String> = [
                "fr", "it", "de", "es", "nl", "be",
                "paris", "roma", "orly", "aeroport", "aerogare", "pending",
                "carte", "paiement", "transaction"
            ]
            return !a.intersection(b).filter { token in
                token.count >= 5 && !stopwords.contains(token)
            }.isEmpty
        }

        func amount2Candidates(for amount: Double) -> [String] {
            let deltas: [Double] = [0, 0.01, -0.01, 0.02, -0.02]
            var out: [String] = []
            for d in deltas {
                let v = String(format: "%.2f", amount + d)
                if !out.contains(v) { out.append(v) }
            }
            return out
        }

        func isPendingTransferFundsLabel(_ label: String) -> Bool {
            label.contains("transfert de fond en cours") || label.contains("transfert de fonds en cours")
        }

        func isBookedTransferFundsLabel(_ label: String) -> Bool {
            label.contains("tdf emis") || label.contains("transfert de fond")
        }

        func bookedEquivalentDecision(_ pending: Transaction) -> (matched: Bool, debug: String) {
            guard let acc = pending.account else { return (false, "noAccount") }
            let amountCandidates = amount2Candidates(for: pending.amount)
            var strictCandidates: [Transaction] = []
            for amount2 in amountCandidates {
                let strictKey = BookedIndexKey(accountId: acc.id, type: pending.type, amount2: amount2)
                strictCandidates.append(contentsOf: bookedByKey[strictKey] ?? [])
            }
            var crossCandidates: [Transaction] = []
            for amount2 in amountCandidates {
                let crossKey = BookedCrossKey(type: pending.type, amount2: amount2)
                crossCandidates.append(contentsOf: (bookedCrossByKey[crossKey] ?? []).filter { $0.account?.id != acc.id })
            }
            var anyCandidates: [Transaction] = []
            for amount2 in amountCandidates {
                let crossKey = BookedCrossKey(type: pending.type, amount2: amount2)
                anyCandidates.append(contentsOf: (bookedAnyByKey[crossKey] ?? []).filter { tx in
                    let id = tx.id
                    return !strictCandidates.contains(where: { $0.id == id })
                        && !crossCandidates.contains(where: { $0.id == id })
                })
            }
            let candidates = strictCandidates + crossCandidates + anyCandidates
            guard !candidates.isEmpty else { return (false, "noCandidate(type+amount)") }

            let pendingDay = cal.startOfDay(for: pending.date)
            let pendingLabel = cachedLabelKey(for: pending.listDisplayTitle)
            let pendingCore = pending.merchant.isEmpty ? EBTransaction.merchantPart(from: pending.note) : pending.merchant
            let pendingTokens = merchantCoreTokensForMerge(pendingCore)
            let pendingIsTransferFunds = isPendingTransferFundsLabel(pendingLabel)
            var bestScore: Double = 0
            var bestInfo: String = "none"

            for booked in candidates {
                let isCrossAccount = booked.account?.id != acc.id
                let bookedDay = cal.startOfDay(for: booked.date)
                let dayDelta = abs(cal.dateComponents([.day], from: pendingDay, to: bookedDay).day ?? 0)
                guard dayDelta <= 7 else { continue }

                let bookedLabel = cachedLabelKey(for: booked.listDisplayTitle)
                if pendingIsTransferFunds && isBookedTransferFundsLabel(bookedLabel) {
                    return (true, "transferFundsPattern")
                }
                if bookedLabel == pendingLabel { return (true, "exactLabel") }
                if bookedLabel.contains(pendingLabel) || pendingLabel.contains(bookedLabel) { return (true, "containsLabel") }
                if let pid = profileId,
                   CustomEquivalenceStore.matches(pendingKey: pendingLabel, bookedKey: bookedLabel, profileId: pid) {
                    return (true, "manualLink")
                }

                let bookedCore = booked.merchant.isEmpty ? EBTransaction.merchantPart(from: booked.note) : booked.merchant
                let bookedTokens = merchantCoreTokensForMerge(bookedCore)
                let score = jaccard(pendingTokens, bookedTokens)
                if score > bestScore {
                    bestScore = score
                    let amt = String(format: "%.2f", booked.amount)
                    let pfx = String(booked.listDisplayTitle.prefix(24))
                    bestInfo = "bestScore=\(String(format: "%.2f", score)) dayDelta=\(dayDelta)d booked=\(amt) '\(pfx)…'"
                }
                if score >= 0.45 { return (true, "score>=0.45") }
                if dayDelta <= 2, score >= 0.30 { return (true, "score>=0.30@2d") }
                if dayDelta <= 3, hasStrongCommonMerchantToken(pendingTokens, bookedTokens) {
                    return (true, "strongMerchantToken@3d")
                }
                if isCrossAccount &&
                    (bookedLabel.contains(pendingLabel) || pendingLabel.contains(bookedLabel)) {
                    return (true, "crossContainsLabel")
                }
            }
            return (false, bestInfo)
        }

        // Dedup PDNG cross-account (Boursorama : même op. sur carte ET courant)
        var seenAvisRef = Set<String>()
        var seenCrossKey = Set<String>()
        var seenPendingKeys = Set<String>()

        let dedupedPending = pendingFetched.filter { tx in
            guard tx.account != nil else { return false }
            if let fid = tx.finaryTransactionId {
                let parts = fid.components(separatedBy: "_")
                if parts.count >= 3 {
                    let ref = parts.dropFirst(2).joined(separator: "_")
                    if seenAvisRef.contains(ref) { return false }
                    seenAvisRef.insert(ref)
                }
            }
            let lk = cachedLabelKey(for: tx.listDisplayTitle)
            let amt = String(format: "%.2f", tx.amount)
            let crossKey = "\(amt)_\(lk)"
            if seenCrossKey.contains(crossKey) { return false }
            seenCrossKey.insert(crossKey)

            let acc = tx.account!
            let day = cal.startOfDay(for: tx.date)
            let key = stableKey(acc: acc.id, day: day, amount: tx.amount, label: lk)
            if seenPendingKeys.contains(key) { return false }
            seenPendingKeys.insert(key)
            return true
        }

        var bookedEquivalentExcludedCount = 0
        var bookedEquivalentExcludedSamples: [String] = []
        var keptUpcomingDiagnostics: [String] = []

        let upcoming = dedupedPending.filter { tx in
            if tx.isVirBankTransferLabel {
                let status = (tx.bankTransactionStatus ?? "").uppercased()
                guard status == "OTHR" else { return false }
            }
            guard let acc = tx.account else { return false }
            guard currentAccountIds.contains(acc.id) else { return false }
            let eq = bookedEquivalentDecision(tx)
            if eq.matched {
                bookedEquivalentExcludedCount += 1
                if bookedEquivalentExcludedSamples.count < 120 {
                    let st = (tx.bankTransactionStatus ?? "nil").uppercased()
                    let d = cal.startOfDay(for: tx.date).formatted(date: .abbreviated, time: .omitted)
                    let amt = String(format: "%.2f", tx.amount)
                    bookedEquivalentExcludedSamples.append("[\(st) \(d) \(amt) '\(tx.listDisplayTitle.prefix(26))…' reason=\(eq.debug)]")
                }
                return false
            }
            if keptUpcomingDiagnostics.count < 120 {
                let st = (tx.bankTransactionStatus ?? "nil").uppercased()
                let d = cal.startOfDay(for: tx.date).formatted(date: .abbreviated, time: .omitted)
                let amt = String(format: "%.2f", tx.amount)
                keptUpcomingDiagnostics.append("[\(st) \(d) \(amt) '\(tx.listDisplayTitle.prefix(26))…' \(eq.debug)]")
            }
            let day = cal.startOfDay(for: tx.date)
            let lk = cachedLabelKey(for: tx.listDisplayTitle)
            let key = stableKey(acc: acc.id, day: day, amount: tx.amount, label: lk)
            return !allPastKeys.contains(key)
        }

        // Tri par proximité à aujourd'hui.
        let todayStart = cal.startOfDay(for: Date())
        let sortedUpcoming = upcoming.sorted { tx1, tx2 in
            let d1 = abs(cal.startOfDay(for: tx1.date).timeIntervalSince(todayStart))
            let d2 = abs(cal.startOfDay(for: tx2.date).timeIntervalSince(todayStart))
            if d1 != d2 { return d1 < d2 }
            return tx1.date < tx2.date
        }

        // Diagnostics (debug)
        let pendingFetchedCount  = pendingFetched.count
        let dedupedPendingCount  = dedupedPending.count
        let upcomingCount        = sortedUpcoming.count

        let virExcludedCount = dedupedPending.filter { tx in
            guard tx.isVirBankTransferLabel else { return false }
            return (tx.bankTransactionStatus ?? "").uppercased() != "OTHR"
        }.count

        let accountMismatchCount = dedupedPending.filter { tx in
            if tx.isVirBankTransferLabel,
               (tx.bankTransactionStatus ?? "").uppercased() != "OTHR" { return false }
            guard let acc = tx.account else { return true }
            return !currentAccountIds.contains(acc.id)
        }.count

        let pastKeyExcludedCount = dedupedPending.filter { tx in
            if tx.isVirBankTransferLabel,
               (tx.bankTransactionStatus ?? "").uppercased() != "OTHR" { return false }
            guard let acc = tx.account else { return false }
            guard currentAccountIds.contains(acc.id) else { return false }
            let day = cal.startOfDay(for: tx.date)
            let lk = cachedLabelKey(for: tx.listDisplayTitle)
            let key = stableKey(acc: acc.id, day: day, amount: tx.amount, label: lk)
            return allPastKeys.contains(key)
        }.count

        let sample = dedupedPending.prefix(120).map { tx in
            let status = (tx.bankTransactionStatus ?? "nil").uppercased()
            let isVir = tx.isVirBankTransferLabel ? "VIR" : "—"
            let date = cal.startOfDay(for: tx.date)
            return "[\(status) \(isVir) \(date.formatted(date: .abbreviated, time: .omitted)) '\(tx.listDisplayTitle.prefix(18))…']"
        }.joined(separator: " ")

        let bookedExcludedSampleText = bookedEquivalentExcludedSamples.isEmpty
            ? "—" : bookedEquivalentExcludedSamples.joined(separator: " ")
        let keptUpcomingDetailsText = keptUpcomingDiagnostics.isEmpty
            ? "—" : keptUpcomingDiagnostics.joined(separator: " ")

        let debugText = """
        Debug \"Transactions à venir\":
        pendingFetched=\(pendingFetchedCount)
        dedupedPending=\(dedupedPendingCount)
        virExcluded=\(virExcludedCount)
        accountMismatch=\(accountMismatchCount)
        bookedEquivalentExcluded=\(bookedEquivalentExcludedCount)
        pastKeyExcluded=\(pastKeyExcludedCount)
        upcoming=\(upcomingCount)
        sample=\(sample.isEmpty ? "—" : sample)
        bookedExcludedSample=\(bookedExcludedSampleText)
        keptUpcomingDetails=\(keptUpcomingDetailsText)
        """

        return UpcomingAndPastKeysResult(
            upcoming: sortedUpcoming,
            pastKeys: currentPastKeys,
            debugInfoText: debugText
        )
    }
}

import Foundation
import SwiftData

/// Gère l'état et la logique du reliquat automatique inter-périodes (auto carry-over).
///
/// **Responsabilités :**
/// - Persister/restaurer le reliquat depuis UserDefaults (scopé par profil)
/// - Calculer le reliquat en début de période : solde actuel − opérations passées depuis le début de période
/// - Maintenir l'historique des reliquats par mois (recalculé à chaque rafraîchissement, jamais figé :
///   un solde en cache périmé au lancement est corrigé dès que le vrai solde arrive)
///
/// Extrait de `DashboardViewModel` pour isoler cette responsabilité (~150 lignes).
@Observable
@MainActor
final class DashboardCarryOverStore {

    // MARK: - État observable

    var periodStart: Date?
    var amount: Double?
    var detectedSalaryAtStart: Double = 0
    var rawBalanceAtComputation: Double = 0
    var netOtherSinceStart: Double = 0

    // MARK: - Snapshot (pour la restauration inter-profils)

    struct Snapshot {
        var periodStart: Date?
        var amount: Double?
        var detectedSalaryAtStart: Double
        var rawBalanceAtComputation: Double
        var netOtherSinceStart: Double
    }

    func captureSnapshot() -> Snapshot {
        Snapshot(
            periodStart: periodStart,
            amount: amount,
            detectedSalaryAtStart: detectedSalaryAtStart,
            rawBalanceAtComputation: rawBalanceAtComputation,
            netOtherSinceStart: netOtherSinceStart
        )
    }

    func restoreSnapshot(_ snap: Snapshot) {
        periodStart = snap.periodStart
        amount = snap.amount
        detectedSalaryAtStart = snap.detectedSalaryAtStart
        rawBalanceAtComputation = snap.rawBalanceAtComputation
        netOtherSinceStart = snap.netOtherSinceStart
    }

    func reset() {
        periodStart = nil
        amount = nil
        detectedSalaryAtStart = 0
        rawBalanceAtComputation = 0
        netOtherSinceStart = 0
    }

    // MARK: - Détail du calcul (per-profile)

    /// Composantes du reliquat d'une période, pour l'expliquer à l'utilisateur.
    struct Breakdown: Codable, Equatable {
        /// Solde de référence : relevé bancaire le plus proche du salaire (sinon solde actuel).
        var balanceAtComputation: Double
        /// Net des opérations entre le salaire et le relevé (salaire compris) ; négatif de la somme
        /// des opérations entre le relevé et le salaire quand le relevé est antérieur.
        var netSinceStart: Double
        /// Salaire(s) détecté(s) dans les 5 premiers jours.
        var detectedSalary: Double
        var computedAt: Date
        /// Date du relevé utilisé (nil = anciens détails, solde au moment du calcul).
        var anchorDate: Date? = nil
        /// Jour d'arrivée du salaire (ou début de période sans salaire détecté).
        var salaryDate: Date? = nil
        /// Relevé éloigné du salaire (ou absent) : valeur reconstituée par les opérations.
        var isEstimated: Bool? = nil

        var amount: Double { balanceAtComputation - netSinceStart }
    }

    /// Au-delà, le reliquat est reconstitué sur trop de jours d'opérations pour être dit exact.
    static let maxExactAnchorDistanceDays = 7

    static func breakdowns(for profileId: UUID) -> [String: Breakdown] {
        let key = ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverBreakdown, profileId: profileId)
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode([String: Breakdown].self, from: data)) ?? [:]
    }

    private static func saveBreakdowns(_ map: [String: Breakdown], profileId: UUID) {
        let key = ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverBreakdown, profileId: profileId)
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(map), forKey: key)
        } catch {
            AppLogger.data.error("CarryOver: encodage du détail impossible — \(error.localizedDescription)")
        }
    }

    // MARK: - Historique statique (per-profile)

    private static let maxHistoryEntries = 48

    /// Retourne l'historique des reliquats (clé = timestamp début de période, valeur = montant).
    static func history(for profileId: UUID) -> [String: Double] {
        let key = ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverHistory, profileId: profileId)
        guard let s = UserDefaults.standard.string(forKey: key),
              let data = s.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: Double].self, from: data)
        else { return [:] }
        return decoded
    }

    private static func saveHistory(_ map: [String: Double], profileId: UUID) {
        let key = ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverHistory, profileId: profileId)
        guard let data = try? JSONEncoder().encode(map),
              let s = String(data: data, encoding: .utf8) else { return }
        UserDefaults.standard.set(s, forKey: key)
    }

    static func mergeHistory(periodStart: Date, amount: Double, profileId: UUID) {
        mergeHistory([String(Int(periodStart.timeIntervalSince1970)): amount], profileId: profileId)
    }

    private static func mergeHistory(_ entries: [String: Double], profileId: UUID) {
        var map = history(for: profileId)
        map.merge(entries) { _, new in new }
        if map.count > maxHistoryEntries {
            let sortedTs = map.keys.compactMap { Int($0) }.sorted()
            let dropCount = map.count - maxHistoryEntries
            for ts in sortedTs.prefix(dropCount) {
                map.removeValue(forKey: String(ts))
            }
        }
        saveHistory(map, profileId: profileId)
    }

    /// Efface toutes les clés UserDefaults du reliquat pour un profil (ex. reset données).
    static func clearPersisted(for profileId: UUID) {
        let ud = UserDefaults.standard
        let bases = [
            UserDefaultsKeys.autoCarryOverPeriodStart,
            UserDefaultsKeys.autoCarryOverAmount,
            UserDefaultsKeys.autoCarryOverDetectedSalary,
            UserDefaultsKeys.autoCarryOverRawBalance,
            UserDefaultsKeys.autoCarryOverNetOther,
            UserDefaultsKeys.autoCarryOverHistory,
            UserDefaultsKeys.autoCarryOverBreakdown
        ]
        for base in bases {
            ud.removeObject(forKey: ProfileStore.defaultsKey(base, profileId: profileId))
        }
    }

    // MARK: - Refresh (appelé par DashboardViewModel.loadPeriodTransactions)

    /// Recalcule le reliquat de la période courante et des périodes récentes.
    ///
    /// Reliquat d'une période = solde actuel − net des opérations passées depuis son début
    /// (= ce qu'il restait sur le compte juste avant le salaire). Recalculé à chaque appel :
    /// l'ancienne version figeait la valeur à la première ouverture de la période, souvent avec
    /// un solde en cache d'avant le salaire → reliquat ≈ −salaire.
    /// - Parameters:
    ///   - context: Contexte SwiftData pour les fetches.
    ///   - defaultsProfileId: Profil source pour la détection des salaires.
    ///   - profileId: Profil actif (clés UserDefaults).
    ///   - isCurrentPeriod: Ne recalcule que sur la période courante.
    ///   - selectedPeriodStart: Début de la période sélectionnée.
    ///   - recentPeriodStarts: Débuts des périodes passées à recalculer (historique « Reliquat par mois »).
    ///   - currentBalance: Solde bancaire courant (API ou comptes liés).
    ///   - currentAccounts: Comptes courants.
    func refresh(
        context: ModelContext,
        defaultsProfileId: UUID,
        profileId: UUID,
        isCurrentPeriod: Bool,
        selectedPeriodStart: Date,
        recentPeriodStarts: [Date] = [],
        currentBalance: Double,
        currentAccounts: [Account]
    ) {
        guard isCurrentPeriod else { return }

        let cal = Calendar.current
        let ps = cal.startOfDay(for: selectedPeriodStart)
        let starts = Array(Set(([ps] + recentPeriodStarts).map { cal.startOfDay(for: $0) })).sorted()
        guard !starts.isEmpty else { return }
        let now = Date()

        // Relevés réels du solde ; sans relevé, le solde actuel sert de référence.
        let journal = BankBalanceJournal.entries(profileId: profileId)
        let anchors = journal.isEmpty ? [BankBalanceJournal.Entry(date: now, balance: currentBalance)] : journal

        // Pour chaque période : jour du salaire puis relevé le plus proche de la veille du salaire.
        struct Plan { let start: Date; let salaryDay: Date; let salary: Double; let anchor: BankBalanceJournal.Entry; let distance: Int }
        let plans: [Plan] = starts.map { start in
            let salary = detectSalaryAtStart(context: context, periodStart: start, defaultsProfileId: defaultsProfileId)
            let salaryDay = cal.startOfDay(for: salary.firstDate ?? start)
            let best = anchors.map { ($0, Self.anchorDistanceDays(anchor: $0.date, salaryDay: salaryDay)) }
                .min { $0.1 < $1.1 }!
            return Plan(start: start, salaryDay: salaryDay, salary: salary.total, anchor: best.0, distance: best.1)
        }

        // Une seule lecture : opérations passées des comptes courants couvrant tous les intervalles.
        let since = plans.map { min($0.salaryDay, cal.startOfDay(for: $0.anchor.date)) }.min() ?? ps
        let booked = bookedCurrentAccountTransactions(context: context, since: since, currentAccounts: currentAccounts)
        // Historique incomplet (synchro qui ne remonte pas assez loin) : pas de valeur plutôt qu'une valeur fausse.
        let earliestKnown = earliestTransactionDate(context: context)

        var history: [String: Double] = [:]
        var details = Self.breakdowns(for: profileId)
        for plan in plans {
            let anchorDay = cal.startOfDay(for: plan.anchor.date)
            let needsHistoryFrom = anchorDay >= plan.salaryDay
                ? plan.salaryDay
                : (cal.date(byAdding: .day, value: 1, to: anchorDay) ?? anchorDay)
            if plan.start != ps, plan.distance > 0, let earliestKnown, earliestKnown > needsHistoryFrom { continue }

            // Solde la veille du salaire = relevé corrigé des opérations entre les deux.
            let correction: Double
            if anchorDay >= plan.salaryDay {
                correction = Self.net(booked.filter {
                    let d = cal.startOfDay(for: $0.date)
                    return d >= plan.salaryDay && d <= anchorDay
                })
            } else {
                correction = -Self.net(booked.filter {
                    let d = cal.startOfDay(for: $0.date)
                    return d > anchorDay && d < plan.salaryDay
                })
            }
            let breakdown = Breakdown(
                balanceAtComputation: plan.anchor.balance,
                netSinceStart: correction,
                detectedSalary: plan.salary,
                computedAt: now,
                anchorDate: plan.anchor.date,
                salaryDate: plan.salaryDay,
                isEstimated: journal.isEmpty || plan.distance > Self.maxExactAnchorDistanceDays
            )
            let key = String(Int(plan.start.timeIntervalSince1970))
            history[key] = breakdown.amount
            details[key] = breakdown

            if plan.start == ps {
                periodStart = ps
                amount = breakdown.amount
                detectedSalaryAtStart = plan.salary
                rawBalanceAtComputation = plan.anchor.balance
                netOtherSinceStart = correction - plan.salary
            }
        }

        let ud = UserDefaults.standard
        ud.set(ps.timeIntervalSince1970, forKey: ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverPeriodStart, profileId: profileId))
        if let amount {
            ud.set(amount, forKey: ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverAmount, profileId: profileId))
        }
        ud.set(detectedSalaryAtStart, forKey: ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverDetectedSalary, profileId: profileId))
        ud.set(rawBalanceAtComputation, forKey: ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverRawBalance, profileId: profileId))
        ud.set(netOtherSinceStart, forKey: ProfileStore.defaultsKey(UserDefaultsKeys.autoCarryOverNetOther, profileId: profileId))
        Self.mergeHistory(history, profileId: profileId)
        Self.saveBreakdowns(details, profileId: profileId)
    }

    // MARK: - Helpers privés

    /// Nombre de jours d'opérations à reconstituer entre un relevé et la veille du salaire.
    static func anchorDistanceDays(anchor: Date, salaryDay: Date) -> Int {
        let cal = Calendar.current
        let eve = cal.date(byAdding: .day, value: -1, to: salaryDay) ?? salaryDay
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: eve), to: cal.startOfDay(for: anchor)).day ?? 0
        // Relevé le jour du salaire ou après : les opérations du jour du salaire sont à retirer aussi.
        return days >= 0 ? days : -days
    }

    private static func net(_ transactions: [Transaction]) -> Double {
        transactions.reduce(0) { $0 + ($1.type == .income ? $1.amount : -$1.amount) }
    }

    private func detectSalaryAtStart(
        context: ModelContext,
        periodStart: Date,
        defaultsProfileId: UUID
    ) -> (total: Double, transactionIds: Set<UUID>, firstDate: Date?) {
        let cal = Calendar.current
        let windowEnd = cal.date(byAdding: .day, value: 5, to: periodStart) ?? periodStart
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= periodStart && t.date < windowEnd && !t.isHidden
            },
            sortBy: [SortDescriptor(\.date, order: .forward)]
        )
        descriptor.fetchLimit = 400
        let incomes = ((try? context.fetch(descriptor)) ?? []).filter { $0.type == .income }
        guard !incomes.isEmpty else { return (0, [], nil) }

        let patterns = SalaryDetection.buildSalaryPatterns(from: incomes, defaultsProfileId: defaultsProfileId)
        var total: Double = 0
        var ids: Set<UUID> = []
        var firstDate: Date?
        for tx in incomes where tx.incomeSource != .refund && !tx.isPendingBankBooking {
            let label = "\(tx.note) \(tx.merchant)".trimmingCharacters(in: .whitespacesAndNewlines)
            let isSalary = tx.incomeSource == .salary
                || SalaryDetection.looksLikeSalary(label: label, defaultsProfileId: defaultsProfileId)
                || SalaryDetection.isLikelySalary(label: label, patterns: patterns)
            if isSalary {
                total += tx.amount
                ids.insert(tx.id)
                if firstDate == nil { firstDate = tx.date }
            }
        }
        return (total, ids, firstDate)
    }

    /// Opérations passées (hors PDNG/OTHR) des comptes courants, datées entre `since` et maintenant.
    private func bookedCurrentAccountTransactions(
        context: ModelContext,
        since: Date,
        currentAccounts: [Account]
    ) -> [Transaction] {
        let now = Date()
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= since && t.date <= now && !t.isHidden
            },
            sortBy: [SortDescriptor(\.date, order: .forward)]
        )
        descriptor.fetchLimit = 20000
        let all = (try? context.fetch(descriptor)) ?? []
        let currentIds = Set(currentAccounts.map(\.id))
        return all.filter { tx in
            guard let acc = tx.account, currentIds.contains(acc.id) else { return false }
            return !tx.isPendingBankBooking
        }
    }

    private func earliestTransactionDate(context: ModelContext) -> Date? {
        var descriptor = FetchDescriptor<Transaction>(sortBy: [SortDescriptor(\.date, order: .forward)])
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first?.date
    }
}

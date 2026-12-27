import Foundation
import SwiftData

// MARK: - Détection du salaire à partir des libellés (explicite + auto)

enum SalaryDetection {
    
    struct PeriodInterval: Identifiable, Equatable {
        var id: String { "\(start.timeIntervalSince1970)_\(end.timeIntervalSince1970)" }
        let start: Date
        let end: Date
        let label: String
    }

    /// Mots-clés génériques pour considérer un revenu comme salaire (détection automatique).
    private static let defaultSalaryKeywords: [String] = [
        "salaire", "paie", "paye", "virement employeur", "remuneration", "rémunération",
        "salaire net", "salaire brut", "employeur", "bulletin"
    ]

    /// Regexes pré-compilées (une seule fois au lancement) pour éviter de recompiler à chaque transaction.
    /// Chaque pattern utilise des word boundaries (\b) pour éviter les faux positifs (ex. "paie" ≠ "paiement").
    /// Les keywords sont normalisés (accents retirés, minuscules) avant compilation pour correspondre
    /// à la string cible qui est elle-même diacritics-folded dans `looksLikeSalary`.
    private static let defaultSalaryRegexes: [NSRegularExpression] = defaultSalaryKeywords.compactMap { keyword in
        let normalized = keyword
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
        return try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: normalized))\\b", options: .caseInsensitive)
    }

    /// Clé UserDefaults (profile-scoped) pour les mots-clés employeur personnalisés.
    private static let customKeywordsKey = "customSalaryKeywords"

    /// Mots-clés employeur personnalisés par l'utilisateur (ex: "acme conseil").
    static var customKeywords: [String] {
        get {
            UserDefaults.standard.stringArray(forKey: ProfileStore.defaultsKey(customKeywordsKey)) ?? []
        }
        set {
            UserDefaults.standard.set(newValue, forKey: ProfileStore.defaultsKey(customKeywordsKey))
        }
    }

    /// Mots-clés personnalisés pour un profil donné (ex. profil source quand les périodes sont ancrées ailleurs).
    static func customKeywords(for profileId: UUID) -> [String] {
        UserDefaults.standard.stringArray(forKey: ProfileStore.defaultsKey(customKeywordsKey, profileId: profileId)) ?? []
    }

    private static func resolvedDefaultsProfileId(_ defaultsProfileId: UUID?) -> UUID {
        defaultsProfileId ?? ProfileStore.shared.activeProfile.id
    }

    static func looksLikeSalary(label: String, defaultsProfileId: UUID? = nil) -> Bool {
        let lower = label
            .lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)

        let custom = customKeywords(for: resolvedDefaultsProfileId(defaultsProfileId))
        // 1. Check custom keywords with simple substring inclusion (users might type partials).
        // Normalise les keywords custom (accents retirés) pour correspondre à `lower` qui est diacritics-folded.
        let customMatch = custom
            .map { $0.lowercased().folding(options: .diacriticInsensitive, locale: .current) }
            .contains { lower.contains($0) }
        if customMatch { return true }
        
        // 2. Utiliser les regexes pré-compilées (word boundaries pour éviter "paie" → "paiement").
        let range = NSRange(location: 0, length: lower.utf16.count)
        return defaultSalaryRegexes.contains { regex in
            regex.firstMatch(in: lower, options: [], range: range) != nil
        }
    }

    /// Dates de début de journée des virements salaire, triées du plus récent au plus ancien (sans doublon de date).
    /// Utilise les transactions explicitement marquées "Salaire" + celles dont le libellé correspond (auto-détection).
    /// Les remboursements (incomeSource == .refund) ne créent jamais une date de salaire.
    static func salaryDatesIncludingAutoDetected(from transactions: [Transaction], defaultsProfileId: UUID? = nil) -> [Date] {
        let cal = Calendar.current
        let pid = resolvedDefaultsProfileId(defaultsProfileId)
        let patterns = buildSalaryPatterns(from: transactions, defaultsProfileId: pid)

        var dateSet: Set<Date> = []
        for t in transactions where t.type == .income && !t.isHidden && t.incomeSource != .refund {
            let label = (t.note + " " + t.merchant).trimmingCharacters(in: .whitespacesAndNewlines)
            let isExplicitSalary = t.incomeSource == .salary
            let matchesPattern = !patterns.isEmpty && isLikelySalary(label: label, patterns: patterns)
            let matchesKeyword = looksLikeSalary(label: label, defaultsProfileId: pid)

            if isExplicitSalary || matchesPattern || matchesKeyword {
                dateSet.insert(cal.startOfDay(for: t.date))
            }
        }
        return dateSet.sorted(by: >)
    }

    /// Quand aucun salaire n'est détecté : déduit des dates de début de période à partir des revenus
    /// (dernier revenu de chaque mois = date de début de la période « mois suivant »).
    /// Les remboursements ne créent pas de période (un mois avec uniquement un remboursement est ignoré).
    static func inferredPeriodStartDatesFromIncome(from transactions: [Transaction]) -> [Date] {
        let cal = Calendar.current
        let incomeNotRefund = transactions.filter {
            $0.type == .income && !$0.isHidden && $0.incomeSource != .refund
        }
        let incomeByMonth = Dictionary(grouping: incomeNotRefund) { t in
            cal.component(.year, from: t.date) * 100 + cal.component(.month, from: t.date)
        }
        var dates: [Date] = []
        for (_, txs) in incomeByMonth {
            guard let last = txs.max(by: { $0.date < $1.date }) else { continue }
            dates.append(cal.startOfDay(for: last.date))
        }
        return Array(Set(dates)).sorted(by: >)
    }

    /// Construit des motifs à partir des transactions déjà marquées "Salaire" (note + marchand).
    /// Ces motifs servent à détecter automatiquement le salaire sur de nouveaux libellés.
    static func buildSalaryPatterns(from transactions: [Transaction], defaultsProfileId: UUID? = nil) -> [String] {
        let pid = resolvedDefaultsProfileId(defaultsProfileId)
        // Si l'utilisateur a explicitement défini ses propres mots-clés (ex: "acme conseil"),
        // on privilégie sa configuration stricte et on désactive l'apprentissage automatique
        // des patterns pour éviter tout faux positif (ex: "VIR DE" interceptant d'autres virements).
        guard customKeywords(for: pid).isEmpty else { return [] }

        let salaryLabels = transactions
            .filter { $0.type == .income && $0.incomeSource == .salary && !$0.isHidden }
            .map { ($0.note + " " + $0.merchant).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var patterns: [String] = []
        let minPatternLength = 10

        for label in salaryLabels {
            let normalized = label
                .uppercased()
                .folding(options: .diacriticInsensitive, locale: .current)
            var noDigits = normalized
            for char in "0123456789" {
                noDigits = noDigits.replacingOccurrences(of: String(char), with: " ")
            }
            let words = noDigits.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            // Un libellé d'un seul mot (« Salaire ») ne donne pas de motif — et `2...1` ferait planter l'app.
            guard words.count >= 2 else { continue }
            for count in 2...min(5, words.count) {
                let prefix = words.prefix(count).joined(separator: " ")
                if prefix.count >= minPatternLength {
                    patterns.append(prefix)
                }
            }
        }

        return Array(Set(patterns)).filter { $0.count >= minPatternLength }
    }

    /// Retourne true si le libellé correspond à un motif salaire connu (d'après les transactions déjà marquées).
    /// Seule direction : le libellé doit **contenir** le motif (pas l'inverse, sinon un label court
    /// comme "BOLT" matcherait un motif long "VIR DE BOLT SAS REFERENCE").
    static func isLikelySalary(label: String, patterns: [String]) -> Bool {
        guard !patterns.isEmpty else { return false }
        let normalized = label
            .uppercased()
            .folding(options: .diacriticInsensitive, locale: .current)
        return patterns.contains { pattern in
            pattern.count >= 6 && normalized.contains(pattern)
        }
    }

    /// Dates de début de journée des virements salaire, triées du plus récent au plus ancien (sans doublon de date).
    /// Uniquement les transactions explicitement marquées incomeSource == .salary.
    static func salaryDates(from transactions: [Transaction]) -> [Date] {
        let cal = Calendar.current
        let dates = transactions
            .filter { $0.type == .income && $0.incomeSource == .salary && !$0.isHidden }
            .map { cal.startOfDay(for: $0.date) }
        return Array(Set(dates)).sorted(by: >)
    }

    /// Applique les règles de détection de salaire rétroactivement sur toutes les transactions.
    /// À appeler lorsque l'utilisateur modifie ses mots-clés dans les réglages.
    @MainActor
    static func applyRetroactiveSalaryDetection(context: ModelContext, fetchLimit: Int = 5_000, defaultsProfileId: UUID? = nil) {
        let descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { !$0.isHidden },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        // Note: fetchLimit is applied to the descriptor below
        var desc = descriptor
        desc.fetchLimit = fetchLimit
        guard let allTransactions = try? context.fetch(desc) else { return }
        let incomes = allTransactions.filter { $0.type == .income }
        
        // On récupère les motifs automatiques (sera vide si l'utilisateur a des mots-clés perso sur le profil).
        // Le profil doit être celui de `context` : avec les mots-clés d'un autre profil, ses salaires seraient dé-marqués.
        let patterns = buildSalaryPatterns(from: incomes, defaultsProfileId: defaultsProfileId)
        var changed = false
        
        for t in incomes {
            // Ne jamais toucher aux remboursements explicitement définis
            guard t.incomeSource != .refund else { continue }
            
            let label = (t.note + " " + t.merchant).trimmingCharacters(in: .whitespacesAndNewlines)
            let isSalaryMatch = looksLikeSalary(label: label, defaultsProfileId: defaultsProfileId) || isLikelySalary(label: label, patterns: patterns)
            
            // Si c'est un salaire d'après les règles, et qu'il n'est pas encore tagué
            if isSalaryMatch && t.incomeSource != .salary {
                t.incomeSource = .salary
                changed = true
            }
            // Si ce *n'est plus* un salaire d'après les règles, et qu'il est auto-tagué
            // (les anciennes extrapolations abusives ou si on a resserré les règles via un mot-clé perso)
            else if !isSalaryMatch && t.incomeSource == .salary {
                t.incomeSource = .other
                changed = true
            }
        }
        
        if changed {
            context.safeSave()
            AppEventBus.shared.emitTransactionsChanged()
        }
    }

    private struct PeriodDatesKey: Hashable {
        let container: ObjectIdentifier
        let profileId: UUID
        let salaryDay: Int
        let today: Date
        let keywords: [String]
    }

    private static let periodDatesMemo = StoreMemo<PeriodDatesKey, [Date]>()

    /// Dates de début de période. Demandées par presque tous les écrans : relues seulement si la base ou les réglages ont changé.
    @MainActor
    static func monthPeriodStartDates(from context: ModelContext, salaryDay: Int = 1, defaultsProfileId: UUID? = nil) -> [Date] {
        let pid = resolvedDefaultsProfileId(defaultsProfileId)
        let key = PeriodDatesKey(
            container: ObjectIdentifier(context.container),
            profileId: pid,
            salaryDay: salaryDay,
            today: Calendar.current.startOfDay(for: Date()),
            keywords: customKeywords(for: pid)
        )
        if let known = periodDatesMemo.value(for: key, in: context) { return known }
        let dates = computeMonthPeriodStartDates(from: context, salaryDay: salaryDay, pid: pid)
        periodDatesMemo.store(dates, for: key, in: context)
        return dates
    }

    @MainActor
    private static func computeMonthPeriodStartDates(from context: ModelContext, salaryDay: Int, pid: UUID) -> [Date] {
        // Fenêtre temporelle + limite : on ne peut pas prédiquer sur `type` (enum) dans SwiftData,
        // donc on charge un lot large. Avec l’ancien plafond (3000 tx récentes *toutes* catégories),
        // une salve de dépenses en cours de mois pouvait exclure tout revenu → hasAnySalary faux
        // et création d’un faux « 1er du mois » (ex. mars sans salaire de mars encore importé).
        let windowStart = Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? .distantPast
        var descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= windowStart && !t.isHidden
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 12_000
        let all = (try? context.fetch(descriptor)) ?? []
        let incomeForSalary = all.filter { $0.type == .income && $0.countsAsIncomeInTotals }
        let detectedSalaryDates = salaryDatesIncludingAutoDetected(from: incomeForSalary, defaultsProfileId: pid)

        let cal = Calendar.current
        let hasAnySalary = !detectedSalaryDates.isEmpty

        // Dès qu’au moins un salaire est détecté : périodes strictement d’un versement au suivant
        // (profil source ou profil ancré sur ce source — même liste de dates partout).
        if hasAnySalary {
            return detectedSalaryDates.sorted(by: >)
        }

        var finalDates: [Date] = []

        // Pas de salaire détecté : repli mois calendaires / jour de salaire (comportement historique).
        let allMonths = Set(all.compactMap { t in
            cal.component(.year, from: t.date) * 100 + cal.component(.month, from: t.date)
        })

        let now = Date()
        let currentMonthKey = cal.component(.year, from: now) * 100 + cal.component(.month, from: now)

        for monthKey in allMonths {
            if monthKey > currentMonthKey {
                continue
            }

            if monthKey >= currentMonthKey {
                if salaryDay > 1 {
                    continue
                }
            }

            let year = monthKey / 100
            let month = monthKey % 100
            if let firstOfMonth = cal.date(from: DateComponents(year: year, month: month, day: 1)) {
                finalDates.append(firstOfMonth)
            }
        }
        
        return finalDates.sorted(by: >)
    }
    
    /// Retourne les intervalles de périodes (début, fin, label) pour une année donnée,
    /// basés sur la détection de salaires (ancre incluse).
    @MainActor
    static func periods(for year: Int, from context: ModelContext, salaryDay: Int = 1, defaultsProfileId: UUID? = nil) -> [PeriodInterval] {
        let cal = Calendar.current
        guard let yearStart = cal.date(from: DateComponents(year: year, month: 1, day: 1)),
              let nextYearStart = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else {
            return []
        }

        let allStarts = monthPeriodStartDates(from: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId)
            .filter { $0 <= Date() }

        let sortedStarts = allStarts.sorted()

        var result: [PeriodInterval] = []

        for i in 0..<sortedStarts.count {
            let start = sortedStarts[i]
            let end: Date
            if i + 1 < sortedStarts.count {
                end = sortedStarts[i + 1]
            } else {
                end = Date.distantFuture
            }

            // Chevauchement avec l’année (période ouverte = fin au prochain salaire, pas au mois civil).
            guard start < nextYearStart && end > yearStart else { continue }

            result.append(PeriodInterval(
                start: start,
                end: end,
                label: start.salaryPeriodLabel(salaryDay: salaryDay)
            ))
        }

        return result.reversed()
    }

    // MARK: - Prédiction du prochain salaire

    struct SalaryPrediction {
        /// Date estimée du prochain virement.
        let predictedDate: Date
        /// Jour du mois le plus fréquent dans l'historique (ex : 28).
        let typicalDayOfMonth: Int
        /// Intervalle médian entre deux salaires (jours).
        let medianIntervalDays: Int
        /// Date du dernier salaire connu.
        let lastSalaryDate: Date
        /// Confiance 0-1 : 1.0 si les dates sont très régulières, moins si variables.
        let confidence: Double
        /// Nombre de jours jusqu'à la date prédite (négatif = en retard).
        var daysUntil: Int {
            Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()),
                                            to: Calendar.current.startOfDay(for: predictedDate)).day ?? 0
        }
    }

    /// Prédit la date du prochain salaire à partir de l'historique des versements détectés.
    /// Retourne `nil` si moins de 2 salaires ont été trouvés dans la fenêtre d'analyse.
    @MainActor
    static func predictNextSalary(from context: ModelContext,
                                  salaryDay: Int = 1,
                                  defaultsProfileId: UUID? = nil) -> SalaryPrediction? {
        predictNextSalary(from: monthPeriodStartDates(from: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId))
    }

    /// Prochain salaire à utiliser pour les prévisions : date prédite, sinon prochain jour de salaire des réglages
    /// (historique trop court, ou salaire en retard de plus de dix jours).
    static func expectedNextSalary(dates: [Date], salaryDay: Int, now: Date = Date()) -> Date {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        if let predicted = predictNextSalary(from: dates)?.predictedDate,
           let limit = cal.date(byAdding: .day, value: -10, to: today), predicted >= limit {
            return cal.startOfDay(for: predicted)
        }
        return cal.nextDate(
            after: today,
            matching: DateComponents(day: max(1, salaryDay), hour: 0),
            matchingPolicy: .previousTimePreservingSmallerComponents
        ) ?? today
    }

    static func predictNextSalary(from periodStarts: [Date]) -> SalaryPrediction? {
        let dates = periodStarts.sorted()  // ASC : du plus ancien au plus récent

        guard dates.count >= 2 else { return nil }

        let cal = Calendar.current

        // 1. Intervalles entre salaires consécutifs (en jours)
        var intervals: [Int] = []
        for i in 1..<dates.count {
            let delta = cal.dateComponents([.day], from: dates[i - 1], to: dates[i]).day ?? 0
            if delta > 5 { intervals.append(delta) }  // ignore doublons accidentels
        }
        guard !intervals.isEmpty else { return nil }

        // 2. Médiane des intervalles
        let sorted = intervals.sorted()
        let median = sorted[sorted.count / 2]

        // 3. Jour du mois le plus fréquent (mode)
        let dayFreq = Dictionary(grouping: dates, by: { cal.component(.day, from: $0) })
            .mapValues(\.count)
        let typicalDay = dayFreq.max(by: { $0.value < $1.value })?.key ?? 1

        // 4. Confiance basée sur la variance des intervalles
        let mean = Double(intervals.reduce(0, +)) / Double(intervals.count)
        let variance = intervals.map { pow(Double($0) - mean, 2) }.reduce(0, +) / Double(intervals.count)
        let stdDev = sqrt(variance)
        let confidence = max(0.0, min(1.0, 1.0 - (stdDev / mean)))

        // 5. Date prédite : dernier salaire + intervalle médian
        let last = dates.last!
        guard var predicted = cal.date(byAdding: .day, value: median, to: last) else { return nil }

        // 6. Ajustement week-end : si le jour prédit est samedi → vendredi, dimanche → lundi
        let weekday = cal.component(.weekday, from: predicted)
        if weekday == 7 {  // Samedi → Vendredi
            predicted = cal.date(byAdding: .day, value: -1, to: predicted) ?? predicted
        } else if weekday == 1 {  // Dimanche → Lundi
            predicted = cal.date(byAdding: .day, value: 1, to: predicted) ?? predicted
        }

        return SalaryPrediction(
            predictedDate: predicted,
            typicalDayOfMonth: typicalDay,
            medianIntervalDays: median,
            lastSalaryDate: last,
            confidence: confidence
        )
    }

    /// Retourne les N dernières périodes détectées.
    @MainActor
    static func latestPeriods(limit: Int, from context: ModelContext, salaryDay: Int = 1, defaultsProfileId: UUID? = nil) -> [PeriodInterval] {
        let allStarts = monthPeriodStartDates(from: context, salaryDay: salaryDay, defaultsProfileId: defaultsProfileId) // Trié DESC
        let count = min(limit, allStarts.count)
        guard count > 0 else { return [] }
        
        let subStarts = Array(allStarts.prefix(count)).sorted() // Trié ASC pour l'itération
        var result: [PeriodInterval] = []
        
        for i in 0..<subStarts.count {
            let start = subStarts[i]
            let end: Date
            if i + 1 < subStarts.count {
                end = subStarts[i + 1]
            } else {
                end = Date.distantFuture
            }
            let label = Date.livingMonthLabel(periodStart: start, periodEndExclusive: end)
            result.append(PeriodInterval(start: start, end: end, label: label))
        }
        
        return result.reversed() // Récent en premier
    }
}

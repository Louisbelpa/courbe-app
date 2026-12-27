import SwiftUI
import SwiftData

@MainActor
enum FinanceAssistantService {
    static func reply(for question: String, periodStart: Date, periodEnd: Date,
                      context: ModelContext, lastCategory: String? = nil) -> FinanceAssistantReply {
        let intent = FinanceAssistantParser.parse(question: question, periodStart: periodStart,
                                                  periodEnd: periodEnd, lastCategory: lastCategory)
        switch intent {
        case .spendByCategory(let question, let period):
            return answerSpendByCategory(question: question, period: period, context: context,
                                         currentPeriodStart: periodStart, currentPeriodEnd: periodEnd)
        case .spendByAllCategories(let period):
            return answerSpendByAllCategories(period: period, context: context)
        case .budgetStatus(let period):
            return answerBudgetStatus(period: period, context: context)
        case .stockGains(let period):
            return answerStockGains(period: period, context: context)
        case .savingsBalance:
            return answerSavings(context: context)
        case .savingsContributions(let period):
            return answerSavingsContributions(period: period, context: context,
                                              currentPeriodStart: periodStart, currentPeriodEnd: periodEnd)
        case .income(let period):
            return answerIncome(period: period, context: context)
        case .currentBalance:
            return answerCurrentBalance(context: context)
        case .recentTransactions(let period):
            return answerRecentTransactions(period: period, context: context)
        case .biggestExpense(let period):
            return answerBiggestExpense(period: period, context: context)
        case .merchantSpend(let merchant, let period):
            return answerMerchantSpend(merchant: merchant, period: period, context: context)
        case .savingsRate(let period):
            return answerSavingsRate(period: period, context: context)
        case .projection:
            return answerProjection(periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .monthComparison:
            return answerMonthComparison(periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .recurringExpenses(let period):
            return answerRecurringExpenses(period: period, context: context)
        case .overBudgetCategories(let period):
            return answerOverBudgetCategories(period: period, context: context)
        case .bestMonth:
            return answerBestMonth(periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .anomalyDetection:
            return answerAnomalyDetection(periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .topMerchants(let period):
            return answerTopMerchants(period: period, context: context)
        case .budgetProjection(let period):
            return answerBudgetProjection(period: period, periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .weekdayVsWeekend(let period):
            return answerWeekdayVsWeekend(period: period, context: context)
        case .weeklyDigest:
            return answerWeeklyDigest(context: context)
        case .duplicateDetection:
            return answerDuplicateDetection(periodStart: periodStart, periodEnd: periodEnd, context: context)
        case .bestCategory(let period):
            return answerBestCategory(period: period, context: context)
        case .spendByWeekday(let period):
            return answerSpendByWeekday(period: period, context: context)
        case .cashFlowWeek:
            return answerCashFlowWeek(context: context)
        case .transactionNotes(let period):
            return answerTransactionNotes(period: period, context: context)
        case .nextSalary:
            return answerNextSalary(context: context)
        case .unknown:
            return FinanceAssistantReply(
                answer: "Question non comprise. Exemples : combien j'ai dépensé en alimentation ce trimestre, mon solde épargne, ou mes gains en bourse ce mois.",
                confidence: 0.2,
                suggestions: [
                    "Combien j'ai dépensé en alimentation ce trimestre ?",
                    "Mon solde épargne",
                    "Mes gains en bourse ce mois"
                ]
            )
        }
    }

    /// Alertes proactives à afficher à l'ouverture de l'assistant.
    static func proactiveAlerts(periodStart: Date, periodEnd: Date, context: ModelContext) -> [String] {
        var alerts: [String] = []
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: periodStart, periodEnd: periodEnd)
        for s in statuses where s.isOverBudget {
            alerts.append("⚠️ Tu dépasses ton budget \(s.category.name.lowercased()) ce mois (\(s.spentAmount.currencyFormatted) / \(s.budgetAmount.currencyFormatted)).")
        }
        return alerts
    }

    private static func answerSpendByCategory(
        question: String,
        period: FinanceAssistantPeriod,
        context: ModelContext,
        currentPeriodStart: Date,
        currentPeriodEnd: Date
    ) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start
        let end = bounds.end

        let categories = (try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\Category.sortOrder)]))) ?? []
        guard let category = resolveCategory(fromQuestion: question, categories: categories) else {
            let examples = categories.prefix(4).map { $0.name.lowercased() }
            let sample = examples.joined(separator: ", ")
            return FinanceAssistantReply(
                answer: "Catégorie introuvable dans ta question. Essaie par exemple : \(sample).",
                confidence: 0.45,
                suggestions: examples.map { "Combien j'ai dépensé en \($0) ce trimestre ?" }
            )
        }

        let target = normalize(category.name)
        let periodDuration = end.timeIntervalSince(start)
        let prevStart = start.addingTimeInterval(-periodDuration)
        let prevEnd = start

        func fetchTotal(from s: Date, to e: Date) -> (Double, [Transaction]) {
            var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
                t.date >= s && t.date < e && !t.isHidden
            })
            desc.fetchLimit = 4000
            let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }
            var total = 0.0
            var related: [Transaction] = []
            for tx in txs {
                var matched = false
                if !tx.splitItems.isEmpty {
                    for split in tx.splitItems where normalize(split.category?.name ?? "") == target {
                        total += split.amount; matched = true
                    }
                } else if normalize(tx.category?.name ?? "") == target {
                    total += tx.amount; matched = true
                }
                if matched { related.append(tx) }
            }
            return (total, related)
        }

        let (total, relatedTransactions) = fetchTotal(from: start, to: end)
        let (prevTotal, _) = fetchTotal(from: prevStart, to: prevEnd)

        // Sparkline : 3 périodes glissantes (de la plus ancienne à la plus récente)
        let period2Start = prevStart.addingTimeInterval(-periodDuration)
        let (prev2Total, _) = fetchTotal(from: period2Start, to: prevStart)
        let sparkline = [prev2Total, prevTotal, total]

        // Labels lisibles sous chaque barre (ex : "Oct", "Nov", "Déc")
        let sparklineLabels: [String] = {
            let df = DateFormatter()
            df.locale = Locale(identifier: "fr_FR")
            switch period {
            case .currentSalaryPeriod:
                df.dateFormat = "MMM"
                return [
                    df.string(from: period2Start).capitalized,
                    df.string(from: prevStart).capitalized,
                    df.string(from: start).capitalized
                ]
            case .currentSalaryTrimester:
                df.dateFormat = "MMM"
                return [
                    df.string(from: period2Start).capitalized,
                    df.string(from: prevStart).capitalized,
                    df.string(from: start).capitalized
                ]
            case .rollingSalaryYear:
                df.dateFormat = "yyyy"
                return [
                    df.string(from: period2Start),
                    df.string(from: prevStart),
                    df.string(from: start)
                ]
            case .rollingDays:
                df.dateFormat = "d MMM"
                return [
                    df.string(from: period2Start).capitalized,
                    df.string(from: prevStart).capitalized,
                    df.string(from: start).capitalized
                ]
            }
        }()

        let label = periodLabel(period: period, start: bounds.start, end: bounds.end)
        var answer = "Tu as dépensé \(total.currencyFormatted) en \(category.name.lowercased()) \(label)."
        // N'ajouter la comparaison que si la question la demande explicitement
        let q = normalize(question)
        let asksComparison = q.contains("par rapport") || q.contains("compare") ||
                             q.contains("evolution") || q.contains("tendance") ||
                             q.contains("plus ou moins") || q.contains("vs") ||
                             q.contains("avant") || q.contains("precedent")
        if asksComparison && prevTotal > 0 {
            let delta = total - prevTotal
            let pct = Int((delta / prevTotal) * 100)
            let sign = delta >= 0 ? "+" : ""
            answer += " \(sign)\(pct)% vs la période précédente."
        }

        return FinanceAssistantReply(
            answer: answer,
            confidence: 0.95,
            suggestions: [
                "Et ce trimestre ?",
                "Est-ce que je suis dans les clous ce mois-ci ?",
                "Mes dépenses par catégorie ce mois"
            ],
            drilldown: FinanceAssistantDrilldown(
                category: category, transactions: relatedTransactions,
                periodStart: bounds.start, periodEnd: bounds.end
            ),
            sparklineValues: sparkline,
            sparklineLabels: sparklineLabels
        )
    }

    /// Retourne le solde total des comptes épargne.
    private static func answerSavings(context: ModelContext) -> FinanceAssistantReply {
        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let savings = accounts.filter {
            let n = normalize($0.name)
            return !$0.isHidden && (
                n.contains("epargne") || n.contains("livret") || n.contains("pel") ||
                n.contains("cel") || n.contains("ldds") || n.contains("lep")
            )
        }
        guard !savings.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucun compte épargne dans l'app pour l'instant.",
                confidence: 0.8,
                suggestions: ["Mes dépenses ce mois", "Mon budget"]
            )
        }
        let total = savings.reduce(0.0) { $0 + $1.balance }
        let lines = savings.map { "\($0.name) : \($0.balance.currencyFormatted)" }.joined(separator: ", ")
        return FinanceAssistantReply(
            answer: "Ton épargne totale est de \(total.currencyFormatted). (\(lines)).",
            confidence: 0.95,
            suggestions: [
                "Mes gains en bourse ce mois",
                "Est-ce que je suis dans les clous ce mois-ci ?"
            ]
        )
    }

    /// Somme des transactions dans les catégories épargne sur la période demandée.
    private static func answerSavingsContributions(
        period: FinanceAssistantPeriod, context: ModelContext,
        currentPeriodStart: Date, currentPeriodEnd: Date
    ) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start
        let end = bounds.end

        let categories = (try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\Category.sortOrder)]))) ?? []
        let savingsCategories = categories.filter {
            let n = normalize($0.name)
            return n.contains("epargne") || n.contains("livret") || n.contains("economie") ||
                   n.contains("economies") || n.contains("pel") || n.contains("cel") || n.contains("ldds")
        }

        guard !savingsCategories.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucune catégorie « épargne » détectée. Vérifie que tes catégories contiennent le mot « épargne » ou « livret ».",
                confidence: 0.7,
                suggestions: ["Mes dépenses par catégorie ce mois", "Mon solde épargne"]
            )
        }

        let savingsNames = Set(savingsCategories.map { normalize($0.name) })

        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = ((try? context.fetch(desc)) ?? []).filter { !$0.isPendingBankBooking }

        var totalByCategory: [String: Double] = [:]
        var relatedTxs: [Transaction] = []

        for tx in txs {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    guard let cat = split.category, savingsNames.contains(normalize(cat.name)) else { continue }
                    totalByCategory[cat.name, default: 0] += split.amount
                    relatedTxs.append(tx)
                }
            } else if let cat = tx.category, savingsNames.contains(normalize(cat.name)) {
                totalByCategory[cat.name, default: 0] += tx.amount
                relatedTxs.append(tx)
            }
        }

        let total = totalByCategory.values.reduce(0, +)
        let label = periodLabel(period: period, start: start, end: end)

        guard total > 0 else {
            return FinanceAssistantReply(
                answer: "Aucun versement épargne \(label).",
                confidence: 0.85,
                suggestions: ["Mon solde épargne", "Mes dépenses par catégorie ce mois"]
            )
        }

        let lines = totalByCategory.sorted { $0.value > $1.value }
            .map { "\($0.key) : \($0.value.currencyFormatted)" }
            .joined(separator: ", ")

        // Comparaison période précédente
        let duration = end.timeIntervalSince(start)
        let prevStart = start.addingTimeInterval(-duration)
        var prevTotal = 0.0
        var prevDesc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= prevStart && t.date < start && !t.isHidden
        })
        prevDesc.fetchLimit = 2000
        let prevTxs = ((try? context.fetch(prevDesc)) ?? []).filter { !$0.isPendingBankBooking }
        for tx in prevTxs {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems where savingsNames.contains(normalize(split.category?.name ?? "")) {
                    prevTotal += split.amount
                }
            } else if savingsNames.contains(normalize(tx.category?.name ?? "")) {
                prevTotal += tx.amount
            }
        }

        let answer = "Tu as mis \(total.currencyFormatted) de côté \(label). (\(lines))."

        let firstCat = savingsCategories.first!
        return FinanceAssistantReply(
            answer: answer,
            confidence: 0.95,
            suggestions: ["Et ce trimestre ?", "Mon solde épargne", "Est-ce que je suis dans les clous ce mois-ci ?"],
            drilldown: FinanceAssistantDrilldown(category: firstCat, transactions: relatedTxs,
                                                 periodStart: start, periodEnd: end)
        )
    }

    // MARK: - Nouveaux intents

    private static func answerIncome(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .income && !$0.isPendingBankBooking }
        let total = txs.reduce(0.0) { $0 + $1.amount }
        let label = periodLabel(period: period, start: start, end: end)
        guard total > 0 else {
            return FinanceAssistantReply(answer: "Aucun revenu enregistré \(label).",
                confidence: 0.85, suggestions: ["Mon solde", "Mon taux d'épargne ce mois"])
        }
        return FinanceAssistantReply(
            answer: "Tu as reçu \(total.currencyFormatted) \(label) (\(txs.count) virement\(txs.count > 1 ? "s" : "")).",
            confidence: 0.95,
            suggestions: ["Mon taux d'épargne ce mois", "Combien j'ai dépensé ce mois ?"])
    }

    private static func answerCurrentBalance(context: ModelContext) -> FinanceAssistantReply {
        let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        let current = accounts.filter { !$0.isHidden && !$0.isSavings }
        guard !current.isEmpty else {
            return FinanceAssistantReply(answer: "Aucun compte courant dans l'app.",
                confidence: 0.8, suggestions: ["Mon solde épargne"])
        }
        let total = current.reduce(0.0) { $0 + $1.balance }
        let lines = current.map { "\($0.name) : \($0.balance.currencyFormatted)" }.joined(separator: ", ")
        return FinanceAssistantReply(
            answer: "Ton solde courant est de \(total.currencyFormatted). (\(lines)).",
            confidence: 0.95,
            suggestions: ["Mon solde épargne", "Mes dépenses ce mois"])
    }

    private static func answerRecentTransactions(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in t.date >= start && t.date < end && !t.isHidden },
            sortBy: [SortDescriptor(\Transaction.date, order: .reverse)]
        )
        desc.fetchLimit = 7
        let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }
        guard !txs.isEmpty else {
            return FinanceAssistantReply(answer: "Aucune dépense récente trouvée.", confidence: 0.85,
                suggestions: ["Mes dépenses par catégorie ce mois"])
        }
        let df = DateFormatter(); df.locale = Locale(identifier: "fr_FR"); df.dateFormat = "d MMM"
        let lines = txs.enumerated().map { i, t in
            "\(i+1). \(df.string(from: t.date)) — \(t.merchant.isEmpty ? (t.category?.name ?? "?") : t.merchant) : \(t.amount.currencyFormatted)"
        }.joined(separator: "\n")
        return FinanceAssistantReply(
            answer: "Tes \(txs.count) dernières dépenses :\n\(lines)",
            confidence: 0.95,
            suggestions: ["Ma plus grosse dépense ce mois", "Mes dépenses par catégorie ce mois"])
    }

    private static func answerBiggestExpense(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }
        guard let top = txs.max(by: { $0.amount < $1.amount }) else {
            return FinanceAssistantReply(answer: "Aucune dépense trouvée sur cette période.", confidence: 0.85,
                suggestions: ["Mes dépenses par catégorie ce mois"])
        }
        let df = DateFormatter(); df.locale = Locale(identifier: "fr_FR"); df.dateFormat = "d MMM"
        let label = periodLabel(period: period, start: start, end: end)
        let merchant = top.merchant.isEmpty ? (top.category?.name ?? "Sans catégorie") : top.merchant
        return FinanceAssistantReply(
            answer: "Ta plus grosse dépense \(label) : \(merchant) le \(df.string(from: top.date)) pour \(top.amount.currencyFormatted).",
            confidence: 0.95,
            suggestions: ["Mes dernières dépenses", "Mes dépenses par catégorie ce mois"])
    }

    private static func answerMerchantSpend(merchant: String, period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        let target = merchant.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = ((try? context.fetch(desc)) ?? []).filter {
            $0.type == .expense && !$0.isPendingBankBooking &&
            $0.merchant.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).contains(target)
        }
        let total = txs.reduce(0.0) { $0 + $1.amount }
        let label = periodLabel(period: period, start: start, end: end)
        guard total > 0 else {
            return FinanceAssistantReply(
                answer: "Aucune dépense chez \"\(merchant)\" \(label).",
                confidence: 0.7, suggestions: ["Mes dernières dépenses", "Mes dépenses par catégorie ce mois"])
        }
        return FinanceAssistantReply(
            answer: "Tu as dépensé \(total.currencyFormatted) chez \(merchant) \(label) (\(txs.count) transaction\(txs.count > 1 ? "s" : "")).",
            confidence: 0.9,
            suggestions: ["Et ce trimestre ?", "Ma plus grosse dépense ce mois"])
    }

    private static func answerSavingsRate(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = (try? context.fetch(desc)) ?? []
        let income = txs.filter { $0.type == .income && !$0.isPendingBankBooking }.reduce(0.0) { $0 + $1.amount }
        guard income > 0 else {
            return FinanceAssistantReply(answer: "Aucun revenu pour calculer ton taux d'épargne.",
                confidence: 0.7, suggestions: ["Combien j'ai reçu ce mois ?"])
        }
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let savingsNames = Set(categories.filter {
            let n = normalize($0.name); return n.contains("epargne") || n.contains("livret")
        }.map { normalize($0.name) })
        let saved = txs.filter { !$0.isPendingBankBooking }.reduce(0.0) { acc, tx in
            if savingsNames.contains(normalize(tx.category?.name ?? "")) { return acc + tx.amount }
            for split in tx.splitItems where savingsNames.contains(normalize(split.category?.name ?? "")) {
                return acc + split.amount
            }
            return acc
        }
        let rate = Int((saved / income) * 100)
        let label = periodLabel(period: period, start: start, end: end)
        let appreciation = rate >= 20 ? "Excellent !" : rate >= 10 ? "Bien." : "Tu peux améliorer ça."
        return FinanceAssistantReply(
            answer: "Ton taux d'épargne \(label) est de \(rate)% (\(saved.currencyFormatted) épargnés sur \(income.currencyFormatted) reçus). \(appreciation)",
            confidence: 0.92,
            suggestions: ["Combien j'ai épargné ce mois ?", "Combien j'ai reçu ce mois ?"])
    }

    private static func answerProjection(periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let now = Date()
        let totalDays = periodEnd.timeIntervalSince(periodStart) / 86400
        let elapsedDays = now.timeIntervalSince(periodStart) / 86400
        guard elapsedDays > 1 else {
            return FinanceAssistantReply(answer: "La période vient de commencer, pas encore assez de données pour projeter.",
                confidence: 0.6, suggestions: ["Mon budget ce mois"])
        }
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= periodStart && t.date < now && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }
        let currentTotal = txs.reduce(0.0) { $0 + $1.amount }
        let projected = currentTotal * (totalDays / elapsedDays)
        let remaining = periodEnd.timeIntervalSince(now) / 86400
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: periodStart, periodEnd: periodEnd)
        let totalBudget = statuses.reduce(0.0) { $0 + $1.budgetAmount }
        var answer = "À ce rythme, tu devrais dépenser \(projected.currencyFormatted) d'ici la fin de la période (il reste \(Int(remaining)) jours)."
        if totalBudget > 0 {
            let delta = projected - totalBudget
            answer += delta > 0 ? " Tu risques de dépasser ton budget de \(delta.currencyFormatted)." : " Tu devrais rester dans ton budget."
        }
        return FinanceAssistantReply(answer: answer, confidence: 0.85,
            suggestions: ["Est-ce que je suis dans les clous ce mois-ci ?", "Mes dépenses par catégorie ce mois"])
    }

    private static func answerMonthComparison(periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let duration = periodEnd.timeIntervalSince(periodStart)
        let prevStart = periodStart.addingTimeInterval(-duration)
        let curStart = periodStart; let curEnd = periodEnd
        var dCur = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in t.date >= curStart && t.date < curEnd && !t.isHidden })
        dCur.fetchLimit = 4000
        let current = ((try? context.fetch(dCur)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }.reduce(0.0) { $0 + $1.amount }
        var dPrev = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in t.date >= prevStart && t.date < curStart && !t.isHidden })
        dPrev.fetchLimit = 4000
        let prev = ((try? context.fetch(dPrev)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }.reduce(0.0) { $0 + $1.amount }
        guard prev > 0 else {
            return FinanceAssistantReply(answer: "Pas assez d'historique pour comparer avec la période précédente.",
                confidence: 0.6, suggestions: ["Mes dépenses par catégorie ce mois"])
        }
        let delta = current - prev
        let pct = Int((delta / prev) * 100)
        let sign = delta >= 0 ? "+" : ""
        let trend = delta > 0 ? "en hausse" : "en baisse"
        return FinanceAssistantReply(
            answer: "Tes dépenses sont \(trend) : \(current.currencyFormatted) ce mois vs \(prev.currencyFormatted) le mois dernier (\(sign)\(pct)%).",
            confidence: 0.92,
            suggestions: ["Mes dépenses par catégorie ce mois", "Est-ce que je suis dans les clous ?"])
    }

    private static func answerRecurringExpenses(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 4000
        let txs = ((try? context.fetch(desc)) ?? []).filter {
            $0.type == .expense && !$0.isPendingBankBooking && $0.isRecurrent
        }
        guard !txs.isEmpty else {
            return FinanceAssistantReply(answer: "Aucune dépense récurrente sur cette période.",
                confidence: 0.85, suggestions: ["Mes dépenses par catégorie ce mois"])
        }
        let total = txs.reduce(0.0) { $0 + $1.amount }
        let top = txs.sorted { $0.amount > $1.amount }.prefix(5)
        let lines = top.map { "\($0.merchant.isEmpty ? ($0.category?.name ?? "?") : $0.merchant) : \($0.amount.currencyFormatted)" }.joined(separator: "\n")
        let label = periodLabel(period: period, start: start, end: end)
        return FinanceAssistantReply(
            answer: "\(txs.count) dépenses récurrentes \(label) pour \(total.currencyFormatted) au total :\n\(lines)",
            confidence: 0.93,
            suggestions: ["Est-ce que je suis dans les clous ce mois-ci ?", "Mes dépenses par catégorie ce mois"])
    }

    private static func answerOverBudgetCategories(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let statuses = BudgetTracker.computeBudgetStatuses(context: context, periodStart: bounds.start, periodEnd: bounds.end)
        let over = statuses.filter { $0.isOverBudget }
        guard !over.isEmpty else {
            return FinanceAssistantReply(
                answer: "Bonne nouvelle, tu ne dépasses aucun budget sur cette période !",
                confidence: 0.95, suggestions: ["Mes dépenses par catégorie ce mois", "Mon taux d'épargne ce mois"])
        }
        let lines = over.map { "\($0.category.name) : \($0.spentAmount.currencyFormatted) / \($0.budgetAmount.currencyFormatted) (+\(Int(($0.spentAmount/$0.budgetAmount - 1)*100))%)" }.joined(separator: "\n")
        return FinanceAssistantReply(
            answer: "\(over.count) catégorie\(over.count > 1 ? "s" : "") dépassée\(over.count > 1 ? "s" : "") :\n\(lines)",
            confidence: 0.95,
            suggestions: ["Est-ce que je suis dans les clous ce mois-ci ?", "Mes dépenses par catégorie ce mois"])
    }

    private static func answerBestMonth(periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let cal = Calendar.current
        let yearStart = cal.date(byAdding: .year, value: -1, to: periodEnd) ?? periodStart
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= yearStart && t.date < periodEnd && !t.isHidden
        })
        desc.fetchLimit = 8000
        let txs = ((try? context.fetch(desc)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }
        var byMonth: [String: Double] = [:]
        let df = DateFormatter(); df.locale = Locale(identifier: "fr_FR"); df.dateFormat = "MMMM yyyy"
        for tx in txs {
            let key = df.string(from: tx.date)
            byMonth[key, default: 0] += tx.amount
        }
        guard let best = byMonth.min(by: { $0.value < $1.value }) else {
            return FinanceAssistantReply(answer: "Pas assez d'historique pour trouver ton meilleur mois.",
                confidence: 0.6, suggestions: ["Mes dépenses par catégorie ce mois"])
        }
        return FinanceAssistantReply(
            answer: "Ton meilleur mois sur 12 mois est \(best.key) avec seulement \(best.value.currencyFormatted) de dépenses.",
            confidence: 0.9,
            suggestions: ["Comparaison ce mois vs le mois dernier", "Mon taux d'épargne ce mois"])
    }

    private static func answerBudgetStatus(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let statuses = BudgetTracker.computeBudgetStatuses(
            context: context,
            periodStart: bounds.start,
            periodEnd: bounds.end
        )

        guard !statuses.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucun budget configuré pour cette période.",
                confidence: 0.9,
                suggestions: ["Combien j'ai dépensé en alimentation ce trimestre ?"],
                drilldown: nil
            )
        }

        let over = statuses.filter { $0.isOverBudget }
        let near = statuses.filter { $0.isNearLimit }
        let globalSpent = statuses.reduce(0) { $0 + $1.spentAmount }
        let globalBudget = statuses.reduce(0) { $0 + $1.budgetAmount }

        let summary: String = over.isEmpty
            ? "Oui, globalement tu es dans les clous"
            : "Pas totalement, tu dépasses certains budgets"

        let details: String
        if let firstOver = over.first {
            details = " Principal dépassement: \(firstOver.category.name) (\(firstOver.spentAmount.currencyFormatted) / \(firstOver.budgetAmount.currencyFormatted))."
        } else if let firstNear = near.first {
            details = " Catégorie à surveiller: \(firstNear.category.name) (\(Int(firstNear.progress * 100))%)."
        } else {
            details = ""
        }

        let label = periodLabel(period: period, start: bounds.start, end: bounds.end)
        let answer = "\(summary) \(label): \(globalSpent.currencyFormatted) dépensés pour \(globalBudget.currencyFormatted) de budget.\(details)"

        return FinanceAssistantReply(
            answer: answer,
            confidence: 0.92,
            suggestions: [
                "Quels budgets sont dépassés ?",
                "Combien j'ai dépensé en transport cette année ?"
            ],
            drilldown: nil
        )
    }

    private static func answerSpendByAllCategories(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start
        let end = bounds.end

        var txDescriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { t in
                t.date >= start && t.date < end && !t.isHidden
            }
        )
        txDescriptor.fetchLimit = 6000
        let txs = ((try? context.fetch(txDescriptor)) ?? []).filter { $0.type == .expense && !$0.isPendingBankBooking }

        guard !txs.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucune dépense \(periodLabel(period: period, start: start, end: end)).",
                confidence: 0.9,
                suggestions: ["Combien j'ai dépensé en alimentation ce mois-ci ?"],
                drilldown: nil
            )
        }

        var totalsByCategory: [String: Double] = [:]
        var total: Double = 0

        for tx in txs {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems {
                    let name = split.category?.name ?? "Non categorise"
                    totalsByCategory[name, default: 0] += split.amount
                    total += split.amount
                }
            } else {
                let name = tx.category?.name ?? "Non categorise"
                totalsByCategory[name, default: 0] += tx.amount
                total += tx.amount
            }
        }

        let top = totalsByCategory
            .sorted { $0.value > $1.value }
            .prefix(6)

        let lines = top.enumerated().map { index, item in
            "\(index + 1). \(item.key): \(item.value.currencyFormatted)"
        }
        let list = lines.joined(separator: "\n")
        let label = periodLabel(period: period, start: start, end: end)
        let answer = "\(label.capitalized), voici tes dépenses par catégorie:\n\(list)\nTotal: \(total.currencyFormatted)."

        return FinanceAssistantReply(
            answer: answer,
            confidence: 0.93,
            suggestions: [
                "Combien j'ai dépensé en restaurants ce mois ?",
                "Mes dépenses par catégorie ce trimestre"
            ],
            drilldown: nil
        )
    }

    private static func answerStockGains(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start
        let end = bounds.end

        let accountDescriptor = FetchDescriptor<FinaryAccount>()
        let accounts = ((try? context.fetch(accountDescriptor)) ?? []).filter { !$0.isHidden && $0.isInvestment }
        let currentTotal = accounts.reduce(0) { $0 + $1.balance }

        guard currentTotal > 0 else {
            return FinanceAssistantReply(
                answer: "Pas encore de portefeuille bourse actif dans l'app.",
                confidence: 0.8,
                suggestions: ["Mes dépenses ce mois"],
                drilldown: nil
            )
        }

        let snapshotDescriptor = FetchDescriptor<PortfolioSnapshot>(sortBy: [SortDescriptor(\PortfolioSnapshot.date)])
        let snapshots = (try? context.fetch(snapshotDescriptor)) ?? []
        let startOfDay = Calendar.current.startOfDay(for: start)
        let tolerance: TimeInterval = 5 * 86_400

        guard let baseline = snapshots
            .filter({ $0.date <= startOfDay })
            .last ?? snapshots.min(by: { abs($0.date.timeIntervalSince(startOfDay)) < abs($1.date.timeIntervalSince(startOfDay)) }),
            abs(baseline.date.timeIntervalSince(startOfDay)) <= tolerance || !snapshots.isEmpty else {
            return FinanceAssistantReply(
                answer: "Historique bourse insuffisant pour répondre \(periodLabel(period: period, start: start, end: end)).",
                confidence: 0.55,
                suggestions: ["Mes gains en bourse ce mois"],
                drilldown: nil
            )
        }

        let gain = currentTotal - baseline.total
        let pct = baseline.total > 0 ? (gain / baseline.total) * 100 : 0
        let signed = gain >= 0 ? "+\(gain.currencyFormatted)" : gain.currencyFormatted
        let pctText = String(format: "%.1f", pct)
        let verb = gain >= 0 ? "gagné" : "perdu"
        let label = periodLabel(period: period, start: start, end: end)
        let answer = "Tu as \(verb) \(signed) (\(pctText)%) en bourse \(label)."

        return FinanceAssistantReply(
            answer: answer,
            confidence: 0.9,
            suggestions: [
                "Et ce trimestre ?",
                "Mes dépenses par catégorie ce mois"
            ],
            drilldown: nil
        )
    }

    private static func resolveCategory(fromQuestion question: String, categories: [Category]) -> Category? {
        let q = normalize(question)
        if q.isEmpty || categories.isEmpty { return nil }

        let aliases: [(needle: String, canonical: String)] = [
            ("resto", "Restaurants"),
            ("restaurant", "Restaurants"),
            ("courses", "Alimentation"),
            ("supermarche", "Alimentation"),
            ("supermarché", "Alimentation"),
            ("shop", "Shopping"),
            ("abonnement", "Abonnements"),
            ("vacance", "Voyages")
        ]

        for alias in aliases where q.contains(normalize(alias.needle)) {
            if let matched = categories.first(where: { normalize($0.name) == normalize(alias.canonical) }) {
                return matched
            }
        }

        let qTokens = tokenSet(q)
        var best: (score: Int, category: Category)?

        for category in categories {
            let name = normalize(category.name)
            if name.isEmpty { continue }

            var score = 0
            if q.contains(name) {
                score += 100 + name.count
            }

            let cTokens = tokenSet(name)
            let overlap = qTokens.intersection(cTokens)
            if !overlap.isEmpty {
                score += overlap.count * 20
                score += overlap.map(\.count).max() ?? 0
            }

            guard score > 0 else { continue }
            if let current = best {
                if score > current.score {
                    best = (score, category)
                }
            } else {
                best = (score, category)
            }
        }

        return best?.category
    }

    private static func periodBounds(period: FinanceAssistantPeriod) -> (start: Date, end: Date) {
        switch period {
        case .currentSalaryPeriod(let start, let end): return (start, end)
        case .currentSalaryTrimester(let start, let end): return (start, end)
        case .rollingSalaryYear(let start, let end): return (start, end)
        case .rollingDays(let start, let end, _): return (start, end)
        }
    }

    private static func periodLabel(period: FinanceAssistantPeriod, start: Date, end: Date) -> String {
        switch period {
        case .currentSalaryTrimester: return "ce trimestre"
        case .currentSalaryPeriod:   return "ce mois"
        case .rollingSalaryYear:     return "cette année"
        case .rollingDays(_, _, let label): return label
        }
    }

    private static func normalize(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}\\s]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func tokenSet(_ value: String) -> Set<String> {
        Set(
            value
                .split(separator: " ")
                .map(String.init)
                .flatMap { token -> [String] in
                    if token.hasSuffix("s"), token.count > 3 {
                        return [token, String(token.dropLast())]
                    }
                    return [token]
                }
                .filter { $0.count >= 3 }
        )
    }

    // MARK: - Nouveaux intents

    /// Détecte les marchands où la dépense du mois dépasse 2× la moyenne des 3 derniers mois.
    private static func answerAnomalyDetection(periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let start = periodStart; let end = periodEnd
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let current = (try? context.fetch(desc)) ?? []

        let threeMonthsAgo = Calendar.current.date(byAdding: .month, value: -3, to: periodStart) ?? periodStart
        let prevStart = threeMonthsAgo; let prevEnd = periodStart
        var descPrev = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= prevStart && t.date < prevEnd && !t.isHidden
        })
        descPrev.fetchLimit = 6000
        let previous = (try? context.fetch(descPrev)) ?? []

        // Totaux par marchand (mois courant)
        var currentByMerchant: [String: Double] = [:]
        for tx in current where tx.type != .income && !tx.merchant.isEmpty {
            currentByMerchant[tx.merchant, default: 0] += tx.amount
        }
        // Moyenne mensuelle par marchand (3 mois passés)
        var prevByMerchant: [String: Double] = [:]
        for tx in previous where tx.type != .income && !tx.merchant.isEmpty {
            prevByMerchant[tx.merchant, default: 0] += tx.amount
        }
        let monthlyAvg = prevByMerchant.mapValues { $0 / 3.0 }

        // Trouver les anomalies : dépense actuelle > 2× la moyenne ET > 20€
        var anomalies: [(merchant: String, current: Double, avg: Double, pct: Int)] = []
        for (merchant, amount) in currentByMerchant {
            let avg = monthlyAvg[merchant] ?? 0
            guard avg > 5, amount > 20 else { continue }
            let ratio = amount / avg
            if ratio >= 2.0 {
                anomalies.append((merchant, amount, avg, Int((ratio - 1) * 100)))
            }
        }
        anomalies.sort { $0.pct > $1.pct }

        guard let top = anomalies.first else {
            return FinanceAssistantReply(
                answer: "Aucune dépense inhabituelle détectée ce mois. Tout semble normal.",
                confidence: 0.85,
                suggestions: ["Mes marchands fréquents", "Mes dépenses ce mois"]
            )
        }
        let others = anomalies.dropFirst().prefix(2).map { "\($0.merchant) (+\($0.pct)%)" }.joined(separator: ", ")
        var answer = "Anomalie détectée chez \(top.merchant) : \(top.current.currencyFormatted) ce mois vs \(top.avg.currencyFormatted) en moyenne (+\(top.pct)%)."
        if !others.isEmpty { answer += " Autres : \(others)." }
        return FinanceAssistantReply(
            answer: answer, confidence: 0.88,
            suggestions: ["Mes dépenses chez \(top.merchant)", "Mes dernières dépenses"],
            richContent: .anomaly(merchant: top.merchant, currentAmount: top.current,
                                  avgAmount: top.avg, increasePercent: top.pct)
        )
    }

    /// Top 3 marchands par montant total sur la période.
    private static func answerTopMerchants(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []
        var byMerchant: [String: (total: Double, count: Int)] = [:]
        for tx in txs where tx.type != .income && !tx.merchant.isEmpty {
            let prev = byMerchant[tx.merchant] ?? (0, 0)
            byMerchant[tx.merchant] = (prev.total + tx.amount, prev.count + 1)
        }
        let top3 = byMerchant.sorted { $0.value.total > $1.value.total }.prefix(3).map {
            (name: $0.key, total: $0.value.total, count: $0.value.count)
        }
        guard !top3.isEmpty else {
            return FinanceAssistantReply(answer: "Aucun marchand trouvé sur cette période.",
                confidence: 0.7, suggestions: ["Mes dernières dépenses"])
        }
        let label = periodLabel(period: period, start: start, end: end)
        let lines = top3.enumerated().map { i, m in
            "\(i+1). \(m.name) : \(m.total.currencyFormatted) (\(m.count) fois)"
        }.joined(separator: ", ")
        return FinanceAssistantReply(
            answer: "Tes \(top3.count) marchands principaux \(label) : \(lines).",
            confidence: 0.9,
            suggestions: ["Mes dépenses chez \(top3.first?.name ?? "Amazon")", "Mes anomalies de dépense"],
            richContent: .topMerchants(items: top3.map { $0 })
        )
    }

    /// Projection de dépassement budget par catégorie (dépense journalière × jours restants).
    private static func answerBudgetProjection(period: FinanceAssistantPeriod, periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let cal = Calendar.current
        let today = Date()
        let daysTotal = max(1, cal.dateComponents([.day], from: periodStart, to: periodEnd).day ?? 30)
        let daysElapsed = max(1, cal.dateComponents([.day], from: periodStart, to: today).day ?? 1)
        let daysLeft = max(0, daysTotal - daysElapsed)

        let start = periodStart; let end = periodEnd
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []
        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []

        var spentByCategory: [String: Double] = [:]
        for tx in txs where tx.type != .income {
            if !tx.splitItems.isEmpty {
                for split in tx.splitItems { spentByCategory[split.category?.name ?? "?", default: 0] += split.amount }
            } else {
                spentByCategory[tx.category?.name ?? "?", default: 0] += tx.amount
            }
        }

        // Trouver la catégorie avec budget qui va dépasser
        var alerts: [(cat: String, spent: Double, projected: Double, limit: Double)] = []
        for cat in categories where (cat.budgetAmount ?? 0) > 0 {
            let spent = spentByCategory[cat.name] ?? 0
            let dailyRate = spent / Double(daysElapsed)
            let projected = spent + dailyRate * Double(daysLeft)
            if let limit = cat.budgetAmount, projected > limit {
                alerts.append((cat.name, spent, projected, limit))
            }
        }
        alerts.sort { ($0.projected - $0.limit) > ($1.projected - $1.limit) }

        guard let top = alerts.first else {
            return FinanceAssistantReply(
                answer: "Aucun dépassement de budget projeté d'ici la fin de période. Bonne gestion !",
                confidence: 0.85,
                suggestions: ["Mon budget", "Mes dépenses par catégorie"]
            )
        }
        let answer = "⚠️ \(top.cat) : \(top.spent.currencyFormatted) dépensés sur \(top.limit.currencyFormatted) de budget. Projection à fin de période : \(top.projected.currencyFormatted) (+\(Int(((top.projected/top.limit)-1)*100))%). \(daysLeft) jours restants."
        return FinanceAssistantReply(
            answer: answer, confidence: 0.88,
            suggestions: ["Mes dépenses en \(top.cat.lowercased())", "Mon budget"],
            richContent: .budgetProjection(categoryName: top.cat, spent: top.spent,
                                           projected: top.projected, limit: top.limit, daysLeft: daysLeft)
        )
    }

    /// Compare la dépense moyenne par jour en semaine vs week-end.
    private static func answerWeekdayVsWeekend(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []

        var weekdayTotal = 0.0; var weekdayDays = Set<Int>()
        var weekendTotal = 0.0; var weekendDays = Set<Int>()
        let cal = Calendar.current
        for tx in txs where tx.type != .income {
            let weekday = cal.component(.weekday, from: tx.date) // 1=Sun,2=Mon…7=Sat
            let dayOfYear = cal.ordinality(of: .day, in: .era, for: tx.date) ?? 0
            if weekday == 1 || weekday == 7 {
                weekendTotal += tx.amount; weekendDays.insert(dayOfYear)
            } else {
                weekdayTotal += tx.amount; weekdayDays.insert(dayOfYear)
            }
        }
        let weekdayAvg = weekdayDays.isEmpty ? 0 : weekdayTotal / Double(weekdayDays.count)
        let weekendAvg = weekendDays.isEmpty ? 0 : weekendTotal / Double(weekendDays.count)
        let label = periodLabel(period: period, start: start, end: end)
        let more = weekendAvg > weekdayAvg ? "plus en week-end" : "plus en semaine"
        let diff = abs(weekendAvg - weekdayAvg)
        return FinanceAssistantReply(
            answer: "Semaine : \(weekdayAvg.currencyFormatted)/jour (\(weekdayTotal.currencyFormatted) total) · Week-end : \(weekendAvg.currencyFormatted)/jour (\(weekendTotal.currencyFormatted) total) \(label). Tu dépenses \(diff.currencyFormatted) \(more) par jour.",
            confidence: 0.88,
            suggestions: ["Mes dépenses ce mois", "Quel jour je dépense le plus ?"],
            richContent: .weekdayVsWeekend(weekdayAvg: weekdayAvg, weekendAvg: weekendAvg,
                                            weekdayTotal: weekdayTotal, weekendTotal: weekendTotal)
        )
    }

    /// Bilan revenus/dépenses des 7 derniers jours.
    private static func answerWeeklyDigest(context: ModelContext) -> FinanceAssistantReply {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -7, to: end) ?? end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 1000
        let txs = (try? context.fetch(desc)) ?? []

        let income = txs.filter { $0.type == .income }.reduce(0.0) { $0 + $1.amount }
        let expenses = txs.filter { $0.type != .income }.reduce(0.0) { $0 + $1.amount }
        let net = income - expenses

        // Top 2 catégories
        var byCat: [String: Double] = [:]
        for tx in txs where tx.type != .income {
            byCat[tx.category?.name ?? "Autre", default: 0] += tx.amount
        }
        let topCats = byCat.sorted { $0.value > $1.value }.prefix(2)
        var highlights: [String] = topCats.map { "\($0.key) : \($0.value.currencyFormatted)" }
        if let biggest = txs.filter({ $0.type != .income }).max(by: { $0.amount < $1.amount }) {
            let merchant = biggest.merchant.isEmpty ? (biggest.category?.name ?? "?") : biggest.merchant
            highlights.append("Plus grosse dépense : \(merchant) \(biggest.amount.currencyFormatted)")
        }

        let netSign = net >= 0 ? "+" : ""
        return FinanceAssistantReply(
            answer: "Bilan des 7 derniers jours — Revenus : \(income.currencyFormatted) · Dépenses : \(expenses.currencyFormatted) · Net : \(netSign)\(net.currencyFormatted).",
            confidence: 0.9,
            suggestions: ["Comparer à la semaine dernière", "Mon flux net"],
            richContent: .weeklyDigest(income: income, expenses: expenses, net: net, highlights: highlights)
        )
    }

    /// Détecte les paires de transactions avec montant identique dans les 48h.
    private static func answerDuplicateDetection(periodStart: Date, periodEnd: Date, context: ModelContext) -> FinanceAssistantReply {
        let start = periodStart; let end = periodEnd
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []

        var duplicates: [(Transaction, Transaction)] = []
        let sortedTxs = txs.sorted { $0.date < $1.date }
        for i in 0..<sortedTxs.count {
            for j in (i+1)..<sortedTxs.count {
                let a = sortedTxs[i]; let b = sortedTxs[j]
                let delta = abs(b.date.timeIntervalSince(a.date))
                guard delta <= 48 * 3600 else { break }
                guard abs(a.amount - b.amount) < 0.01 && a.amount > 5 else { continue }
                guard a.type == b.type else { continue }
                duplicates.append((a, b))
            }
        }
        guard !duplicates.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucun doublon détecté sur cette période. Tes transactions semblent toutes uniques.",
                confidence: 0.85,
                suggestions: ["Mes dernières dépenses", "Mes anomalies"]
            )
        }
        let (a, b) = duplicates[0]
        let mA = a.merchant.isEmpty ? (a.category?.name ?? "?") : a.merchant
        let df = DateFormatter(); df.dateFormat = "d MMM HH:mm"; df.locale = Locale(identifier: "fr_FR")
        let answer = "\(duplicates.count) doublon\(duplicates.count > 1 ? "s" : "") potentiel\(duplicates.count > 1 ? "s" : "") détecté\(duplicates.count > 1 ? "s" : ""). Exemple : \(mA) · \(a.amount.currencyFormatted) · \(df.string(from: a.date)) et \(df.string(from: b.date))."
        return FinanceAssistantReply(
            answer: answer, confidence: 0.82,
            suggestions: ["Mes dernières dépenses", "Mes anomalies de dépense"]
        )
    }

    /// Catégorie où la dépense a le plus baissé vs la période précédente.
    private static func answerBestCategory(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        let duration = end.timeIntervalSince(start)
        let prevStart = start.addingTimeInterval(-duration); let prevEnd = start

        var desc1 = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc1.fetchLimit = 2000
        var desc2 = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= prevStart && t.date < prevEnd && !t.isHidden
        })
        desc2.fetchLimit = 2000

        let current = (try? context.fetch(desc1)) ?? []
        let previous = (try? context.fetch(desc2)) ?? []

        func totals(_ txs: [Transaction]) -> [String: Double] {
            var d: [String: Double] = [:]
            for tx in txs where tx.type != .income {
                d[tx.category?.name ?? "Autre", default: 0] += tx.amount
            }
            return d
        }
        let cur = totals(current); let prev = totals(previous)

        var bestCat: (name: String, saved: Double, pct: Int)?
        for (name, curAmount) in cur {
            guard let prevAmount = prev[name], prevAmount > 20 else { continue }
            let saved = prevAmount - curAmount
            if saved > 0 {
                let pct = Int((saved / prevAmount) * 100)
                if bestCat == nil || saved > bestCat!.saved { bestCat = (name, saved, pct) }
            }
        }
        guard let best = bestCat else {
            return FinanceAssistantReply(
                answer: "Pas encore assez de données pour comparer. Reviens en fin de période !",
                confidence: 0.6,
                suggestions: ["Mes dépenses par catégorie", "Ma meilleure période"]
            )
        }
        let label = periodLabel(period: period, start: start, end: end)
        return FinanceAssistantReply(
            answer: "Bravo ! Tu as économisé \(best.saved.currencyFormatted) en \(best.name.lowercased()) \(label) (-\(best.pct)% vs période précédente).",
            confidence: 0.9,
            suggestions: ["Ma pire catégorie ce mois", "Mes dépenses par catégorie"],
            richContent: .bestCategory(name: best.name, saved: best.saved, deltaPercent: best.pct)
        )
    }

    /// Répartition des dépenses par jour de la semaine (agrégat sur la période).
    private static func answerSpendByWeekday(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []

        // Index 0=Lun … 6=Dim. Calendar.weekday: 1=Sun,2=Mon…7=Sat
        var amounts = [Double](repeating: 0, count: 7)
        let cal = Calendar.current
        for tx in txs where tx.type != .income {
            let wd = cal.component(.weekday, from: tx.date) // 1=Sun
            let idx = wd == 1 ? 6 : wd - 2  // convert to 0=Mon…6=Sun
            amounts[idx] += tx.amount
        }

        let days = ["Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim"]
        if let maxIdx = amounts.indices.max(by: { amounts[$0] < amounts[$1] }), amounts[maxIdx] > 0 {
            let label = periodLabel(period: period, start: start, end: end)
            return FinanceAssistantReply(
                answer: "Tu dépenses le plus le \(days[maxIdx]) (\(amounts[maxIdx].currencyFormatted) total \(label)). Tendance : \(days.enumerated().filter { amounts[$0.offset] > 0 }.map { "\($0.element) \(amounts[$0.offset].currencyFormatted)" }.joined(separator: ", ")).",
                confidence: 0.88,
                suggestions: ["Weekend vs semaine", "Mes dépenses ce mois"],
                richContent: .weekdayHeatmap(amounts: amounts)
            )
        }
        return FinanceAssistantReply(answer: "Pas assez de données pour calculer.",
            confidence: 0.5, suggestions: ["Mes dépenses ce mois"])
    }

    /// Flux net (revenus − dépenses) des 7 derniers jours.
    private static func answerCashFlowWeek(context: ModelContext) -> FinanceAssistantReply {
        let end = Date()
        let start = Calendar.current.date(byAdding: .day, value: -7, to: end) ?? end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 1000
        let txs = (try? context.fetch(desc)) ?? []
        let income = txs.filter { $0.type == .income }.reduce(0.0) { $0 + $1.amount }
        let expenses = txs.filter { $0.type != .income }.reduce(0.0) { $0 + $1.amount }
        let net = income - expenses
        let sign = net >= 0 ? "+" : ""
        let trend = net >= 0 ? "positif — tu as mis de côté de l'argent." : "négatif — tu as dépensé plus que reçu."
        return FinanceAssistantReply(
            answer: "Flux net des 7 derniers jours : \(sign)\(net.currencyFormatted). Revenus : \(income.currencyFormatted) · Dépenses : \(expenses.currencyFormatted). Cash flow \(trend)",
            confidence: 0.9,
            suggestions: ["Bilan de ma semaine", "Mon taux d'épargne"],
            richContent: .cashFlow(net: net, income: income, expenses: expenses)
        )
    }

    /// Fréquence des notes de transaction sur la période.
    private static func answerTransactionNotes(period: FinanceAssistantPeriod, context: ModelContext) -> FinanceAssistantReply {
        let bounds = periodBounds(period: period)
        let start = bounds.start; let end = bounds.end
        var desc = FetchDescriptor<Transaction>(predicate: #Predicate<Transaction> { t in
            t.date >= start && t.date < end && !t.isHidden
        })
        desc.fetchLimit = 2000
        let txs = (try? context.fetch(desc)) ?? []

        var noteFreq: [String: Int] = [:]
        for tx in txs {
            let note = tx.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !note.isEmpty else { continue }
            noteFreq[note, default: 0] += 1
        }
        guard !noteFreq.isEmpty else {
            return FinanceAssistantReply(
                answer: "Aucune note de transaction trouvée sur cette période. Pense à annoter tes dépenses importantes !",
                confidence: 0.8,
                suggestions: ["Mes dernières dépenses", "Mes dépenses ce mois"]
            )
        }
        let top = noteFreq.sorted { $0.value > $1.value }.prefix(5)
        let label = periodLabel(period: period, start: start, end: end)
        let lines = top.map { "\"\($0.key)\" ×\($0.value)" }.joined(separator: ", ")
        let totalNoted = noteFreq.values.reduce(0, +)
        return FinanceAssistantReply(
            answer: "\(totalNoted) transactions annotées \(label). Notes fréquentes : \(lines).",
            confidence: 0.88,
            suggestions: ["Mes dernières dépenses", "Mes dépenses par catégorie"]
        )
    }

    /// Prédit la date du prochain salaire d'après l'historique des versements.
    private static func answerNextSalary(context: ModelContext) -> FinanceAssistantReply {
        guard let prediction = SalaryDetection.predictNextSalary(from: context) else {
            return FinanceAssistantReply(
                answer: "Historique de salaires insuffisant pour une prédiction. Au moins 2 virements salaire enregistrés sont nécessaires.",
                confidence: 0.4,
                suggestions: ["Mes revenus ce mois", "Mon solde disponible"]
            )
        }

        let df = DateFormatter()
        df.locale = Locale(identifier: "fr_FR")
        df.dateFormat = "EEEE d MMMM"
        let dateStr = df.string(from: prediction.predictedDate).capitalized

        let days = prediction.daysUntil
        let timing: String
        if days == 0 {
            timing = "c'est aujourd'hui"
        } else if days < 0 {
            timing = "il est en retard de \(-days) jour\(-days > 1 ? "s" : "")"
        } else if days == 1 {
            timing = "c'est demain"
        } else {
            timing = "dans \(days) jour\(days > 1 ? "s" : "")"
        }

        let confidenceLabel: String
        switch prediction.confidence {
        case 0.85...: confidenceLabel = "Très régulier"
        case 0.65...: confidenceLabel = "Assez régulier"
        default:      confidenceLabel = "Dates variables"
        }

        let lastDf = DateFormatter()
        lastDf.locale = Locale(identifier: "fr_FR")
        lastDf.dateFormat = "d MMMM"
        let lastStr = lastDf.string(from: prediction.lastSalaryDate)

        let answer = "Prochain salaire estimé : \(dateStr) (\(timing)). Basé sur un cycle de \(prediction.medianIntervalDays) jours, jour habituel le \(prediction.typicalDayOfMonth) du mois. Dernier reçu le \(lastStr). \(confidenceLabel)."

        return FinanceAssistantReply(
            answer: answer,
            confidence: prediction.confidence,
            suggestions: ["Mes revenus ce mois", "Mon taux d'épargne", "Est-ce que je vais tenir fin de mois ?"]
        )
    }
}

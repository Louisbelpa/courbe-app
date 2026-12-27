import Foundation

enum FinanceAssistantParser {
    /// lastCategory : nom de la dernière catégorie mentionnée (contexte de session pour les follow-ups).
    static func parse(question: String, periodStart: Date, periodEnd: Date,
                      lastCategory: String? = nil) -> FinanceAssistantIntent {
        let q = normalized(question)
        let cal = Calendar.current

        func trimesterPeriod() -> FinanceAssistantPeriod {
            let start = cal.date(byAdding: .month, value: -2, to: periodStart) ?? periodStart
            return .currentSalaryTrimester(start: start, end: periodEnd)
        }

        func rollingYearPeriod() -> FinanceAssistantPeriod {
            let start = cal.date(byAdding: .year, value: -1, to: periodEnd) ?? periodStart
            return .rollingSalaryYear(start: start, end: periodEnd)
        }

        func selectedPeriod() -> FinanceAssistantPeriod {
            let now = Date()
            let startOfToday = cal.startOfDay(for: now)

            // Aujourd'hui
            if q.contains("aujourd hui") || q.contains("ce jour") || q.contains("journee") {
                return .rollingDays(start: startOfToday, end: now, label: "aujourd'hui")
            }

            // Hier
            if q.contains("hier") {
                let startOfYesterday = cal.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
                return .rollingDays(start: startOfYesterday, end: startOfToday, label: "hier")
            }

            // N derniers jours — extrait le nombre depuis la question ("2 derniers jours", "5 jours")
            if q.contains("derniers jours") || q.contains("derniers jour") || q.contains("dernier jour") {
                let words = q.components(separatedBy: " ")
                let n = words.compactMap({ Int($0) }).first ?? 7
                let start = cal.date(byAdding: .day, value: -n, to: startOfToday) ?? startOfToday
                return .rollingDays(start: start, end: now,
                                    label: n == 1 ? "hier" : "les \(n) derniers jours")
            }

            // Cette semaine (depuis lundi)
            if q.contains("cette semaine") || q.contains("semaine en cours") {
                var comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
                comps.weekday = 2  // lundi
                let startOfWeek = cal.date(from: comps) ?? startOfToday
                return .rollingDays(start: startOfWeek, end: now, label: "cette semaine")
            }

            // Semaine dernière
            if q.contains("semaine derniere") || q.contains("semaine passee") {
                var comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
                comps.weekday = 2
                let startOfThisWeek = cal.date(from: comps) ?? startOfToday
                let startOfLastWeek = cal.date(byAdding: .weekOfYear, value: -1, to: startOfThisWeek) ?? startOfToday
                return .rollingDays(start: startOfLastWeek, end: startOfThisWeek, label: "la semaine dernière")
            }

            // 7 derniers jours / dernière semaine glissante
            if q.contains("7 jours") || q.contains("sept jours") || q.contains("7 derniers") {
                let start = cal.date(byAdding: .day, value: -7, to: startOfToday) ?? startOfToday
                return .rollingDays(start: start, end: now, label: "les 7 derniers jours")
            }

            // 30 derniers jours
            if q.contains("30 jours") || q.contains("trente jours") || q.contains("30 derniers") {
                let start = cal.date(byAdding: .day, value: -30, to: startOfToday) ?? startOfToday
                return .rollingDays(start: start, end: now, label: "les 30 derniers jours")
            }

            // Mois dernier
            if q.contains("mois dernier") || q.contains("mois passe") {
                let startOfThisMonth = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? periodStart
                let startOfLastMonth = cal.date(byAdding: .month, value: -1, to: startOfThisMonth) ?? periodStart
                return .rollingDays(start: startOfLastMonth, end: startOfThisMonth, label: "le mois dernier")
            }

            // Année / trimestre / mois courant
            if q.contains("annee") || q.contains("annuel") || q.contains("12 mois") || q.contains("douze mois") {
                return rollingYearPeriod()
            }
            if q.contains("trimestre") {
                return trimesterPeriod()
            }
            return .currentSalaryPeriod(start: periodStart, end: periodEnd)
        }

        // Follow-up contextuel : "Et le mois dernier ?", "Et ce trimestre ?" sans répéter la catégorie.
        let isFollowUp = (q.hasPrefix("et ") || q.hasPrefix("et?") || q == "et") && lastCategory != nil
        if isFollowUp, let cat = lastCategory {
            return .spendByCategory(question: cat, period: selectedPeriod())
        }

        // Prochain salaire
        if q.contains("prochain salaire") || q.contains("quand arrive") || q.contains("quand tombe") ||
           (q.contains("date") && q.contains("salaire")) || q.contains("prochain virement") ||
           q.contains("salaire arrive") || q.contains("salaire quand") {
            return .nextSalary
        }

        // Revenus
        if q.contains("recu") || q.contains("revenus") || q.contains("rentre") ||
           q.contains("entrees") || q.contains("salaire") && !q.contains("depense") {
            return .income(period: selectedPeriod())
        }

        // Solde courant
        if (q.contains("solde") || q.contains("disponible") ||
            (q.contains("combien j ai") && !q.contains("depens") && !q.contains("verse") && !q.contains("chez") && !q.contains("epargne") && !q.contains("gagne") && !q.contains("recu"))) &&
            !q.contains("epargne") && !q.contains("livret") {
            return .currentBalance
        }

        // Meilleur mois
        if q.contains("meilleur mois") || q.contains("mois le moins") || q.contains("moins depense cette annee") {
            return .bestMonth
        }

        // Comparaison mois vs mois
        if q.contains("compare") || q.contains("comparaison") || q.contains("vs le mois") || q.contains("rapport au mois") {
            return .monthComparison
        }

        // Projection fin de période
        if q.contains("tenir") || q.contains("projection") || q.contains("fin de mois") ||
           q.contains("vais je") || q.contains("vais-je") {
            return .projection
        }

        // Taux d'épargne
        if q.contains("taux") && (q.contains("epargne") || q.contains("economie")) {
            return .savingsRate(period: selectedPeriod())
        }

        // Budget dépassé / trop dépensé
        if q.contains("dans les clous") || q.contains("trop depense") || q.contains("depassement") {
            return .overBudgetCategories(period: selectedPeriod())
        }
        if q.contains("budget") || q.contains("depasse") {
            return .budgetStatus(period: selectedPeriod())
        }

        // Bourse
        if q.contains("bourse") || q.contains("invest") || q.contains("portefeuille") ||
           q.contains("gain") || q.contains("performance") {
            return .stockGains(period: selectedPeriod())
        }

        // Épargne
        if q.contains("epargne") || q.contains("livret") || q.contains("economies") || q.contains("economie") {
            let isContribution = q.contains("combien") || q.contains("verse") || q.contains("mis de cote") ||
                                 q.contains("economise") || q.contains("epargne ce")
            return isContribution ? .savingsContributions(period: selectedPeriod()) : .savingsBalance
        }

        // Abonnements / récurrents
        if q.contains("abonnement") || q.contains("recurrent") || q.contains("charges fixes") ||
           q.contains("mensualite") || q.contains("fixe") {
            return .recurringExpenses(period: selectedPeriod())
        }

        // Dépenses chez un marchand ("chez Carrefour", "chez Amazon"…)
        if q.contains("chez ") {
            let parts = q.components(separatedBy: "chez ")
            let merchant = parts.last?.components(separatedBy: " ").first(where: { $0.count > 1 }) ?? ""
            if !merchant.isEmpty {
                return .merchantSpend(merchant: merchant, period: selectedPeriod())
            }
        }

        // Plus grosse dépense
        if q.contains("plus grosse") || q.contains("plus grande") || q.contains("plus chere") ||
           q.contains("record") || q.contains("plus importante") {
            return .biggestExpense(period: selectedPeriod())
        }

        // Dernières transactions
        if q.contains("dernieres") || q.contains("recentes") || q.contains("derniers achats") ||
           q.contains("liste") && q.contains("depense") {
            return .recentTransactions(period: selectedPeriod())
        }

        // Anomalies de dépense
        if q.contains("inhabituel") || q.contains("anormal") || q.contains("bizarre") ||
           q.contains("suspect") || q.contains("depense etrange") {
            return .anomalyDetection
        }

        // Top marchands fréquents
        if q.contains("marchand") || q.contains("chez qui") || q.contains("plus souvent") ||
           (q.contains("top") && q.contains("depens")) || q.contains("favoris") {
            return .topMerchants(period: selectedPeriod())
        }

        // Projection dépassement budget par catégorie
        if (q.contains("quand") && q.contains("depasse")) || q.contains("projection budget") ||
           (q.contains("reste") && q.contains("budget")) || q.contains("avant de depasser") {
            return .budgetProjection(period: selectedPeriod())
        }

        // Weekend vs semaine
        if q.contains("weekend") || q.contains("week-end") ||
           (q.contains("samedi") || q.contains("dimanche")) && q.contains("semaine") {
            return .weekdayVsWeekend(period: selectedPeriod())
        }

        // Bilan/résumé de la semaine
        if (q.contains("bilan") || q.contains("resume")) && q.contains("semaine") {
            return .weeklyDigest
        }

        // Doublons
        if q.contains("doublon") || q.contains("deux fois") ||
           (q.contains("double") && q.contains("paiement")) {
            return .duplicateDetection
        }

        // Meilleure catégorie (économies)
        if q.contains("mieux gere") || q.contains("meilleure categorie") ||
           (q.contains("moins depense") && q.contains("categorie")) ||
           q.contains("ou j ai economise") {
            return .bestCategory(period: selectedPeriod())
        }

        // Jour de la semaine le plus dépensier
        if (q.contains("quel jour") || q.contains("jour le plus") || q.contains("jour semaine")) &&
           !q.contains("mois") && !q.contains("date") {
            return .spendByWeekday(period: selectedPeriod())
        }

        // Cash flow / flux net
        if q.contains("flux") || q.contains("cash flow") ||
           (q.contains("entrees") && q.contains("sorties")) ||
           (q.contains("net") && q.contains("semaine")) {
            return .cashFlowWeek
        }

        // Notes de transactions
        if q.contains("note") || q.contains("memo") || q.contains("annotation") {
            return .transactionNotes(period: selectedPeriod())
        }

        // Dépenses générales
        if q.contains("combien") || q.contains("depens") || q.contains("depense") {
            let period = selectedPeriod()
            if q.contains("par categorie") || q.contains("categories") {
                return .spendByAllCategories(period: period)
            }
            return .spendByCategory(question: question, period: period)
        }

        return .unknown
    }

    private static func normalized(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


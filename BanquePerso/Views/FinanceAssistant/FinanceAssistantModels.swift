import SwiftUI
import SwiftData

struct FinanceAssistantMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
    let drilldown: FinanceAssistantDrilldown?
    let suggestions: [String]
    let sparklineValues: [Double]?
    let sparklineLabels: [String]?
    let richContent: FinanceAssistantRichContent?

    init(isUser: Bool, text: String, drilldown: FinanceAssistantDrilldown? = nil,
         suggestions: [String] = [], sparklineValues: [Double]? = nil,
         sparklineLabels: [String]? = nil, richContent: FinanceAssistantRichContent? = nil) {
        self.isUser = isUser
        self.text = text
        self.drilldown = drilldown
        self.suggestions = suggestions
        self.sparklineValues = sparklineValues
        self.sparklineLabels = sparklineLabels
        self.richContent = richContent
    }
}

enum FinanceAssistantIntent {
    case spendByCategory(question: String, period: FinanceAssistantPeriod)
    case spendByAllCategories(period: FinanceAssistantPeriod)
    case budgetStatus(period: FinanceAssistantPeriod)
    case stockGains(period: FinanceAssistantPeriod)
    case savingsBalance
    case savingsContributions(period: FinanceAssistantPeriod)
    case income(period: FinanceAssistantPeriod)
    case currentBalance
    case recentTransactions(period: FinanceAssistantPeriod)
    case biggestExpense(period: FinanceAssistantPeriod)
    case merchantSpend(merchant: String, period: FinanceAssistantPeriod)
    case savingsRate(period: FinanceAssistantPeriod)
    case projection
    case monthComparison
    case recurringExpenses(period: FinanceAssistantPeriod)
    case overBudgetCategories(period: FinanceAssistantPeriod)
    case bestMonth
    // Nouveaux intents
    case anomalyDetection
    case topMerchants(period: FinanceAssistantPeriod)
    case budgetProjection(period: FinanceAssistantPeriod)
    case weekdayVsWeekend(period: FinanceAssistantPeriod)
    case weeklyDigest
    case duplicateDetection
    case bestCategory(period: FinanceAssistantPeriod)
    case spendByWeekday(period: FinanceAssistantPeriod)
    case cashFlowWeek
    case transactionNotes(period: FinanceAssistantPeriod)
    case nextSalary
    case unknown
}

/// Contenu visuel riche attaché à une réponse de l'assistant.
enum FinanceAssistantRichContent {
    case topMerchants(items: [(name: String, total: Double, count: Int)])
    case budgetProjection(categoryName: String, spent: Double, projected: Double, limit: Double, daysLeft: Int)
    case weekdayVsWeekend(weekdayAvg: Double, weekendAvg: Double, weekdayTotal: Double, weekendTotal: Double)
    case weeklyDigest(income: Double, expenses: Double, net: Double, highlights: [String])
    case bestCategory(name: String, saved: Double, deltaPercent: Int)
    case weekdayHeatmap(amounts: [Double])   // [Lun, Mar, Mer, Jeu, Ven, Sam, Dim]
    case cashFlow(net: Double, income: Double, expenses: Double)
    case anomaly(merchant: String, currentAmount: Double, avgAmount: Double, increasePercent: Int)
}

enum FinanceAssistantPeriod {
    /// Période courante provenant du Dashboard (respecte la détection salaire déjà calculée).
    case currentSalaryPeriod(start: Date, end: Date)
    /// 3 périodes glissantes à partir de la période courante du Dashboard.
    case currentSalaryTrimester(start: Date, end: Date)
    /// 12 derniers mois glissants basés sur la période salaire courante du Dashboard.
    case rollingSalaryYear(start: Date, end: Date)
    /// Fenêtre glissante quelconque (aujourd'hui, hier, N jours, semaine…).
    /// `label` est le libellé oral pré-calculé ("aujourd'hui", "les 3 derniers jours"…).
    case rollingDays(start: Date, end: Date, label: String)
}

struct FinanceAssistantReply {
    let answer: String
    let confidence: Double
    let suggestions: [String]
    let drilldown: FinanceAssistantDrilldown?
    let sparklineValues: [Double]?
    let sparklineLabels: [String]?
    let richContent: FinanceAssistantRichContent?

    init(answer: String, confidence: Double, suggestions: [String],
         drilldown: FinanceAssistantDrilldown? = nil,
         sparklineValues: [Double]? = nil, sparklineLabels: [String]? = nil,
         richContent: FinanceAssistantRichContent? = nil) {
        self.answer = answer
        self.confidence = confidence
        self.suggestions = suggestions
        self.drilldown = drilldown
        self.sparklineValues = sparklineValues
        self.sparklineLabels = sparklineLabels
        self.richContent = richContent
    }
}

struct FinanceAssistantDrilldown {
    let category: Category
    let transactions: [Transaction]
    let periodStart: Date
    let periodEnd: Date
}


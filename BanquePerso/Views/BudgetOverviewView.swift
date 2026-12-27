import SwiftUI
import SwiftData

/// Vue détaillée du suivi des budgets par catégorie pour la période en cours.
struct BudgetOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    private var salaryDay: Int { profileManager.effectiveSalaryDay() }
    @Environment(ProfilePreferences.self) private var prefs
    @State private var statuses: [BudgetTracker.BudgetStatus] = []

    @State private var periodStart: Date = Date()
    @State private var periodEnd: Date = Date()
    @State private var periodLabel: String = ""

    /// Fin effective de la période : si distantFuture (période courante sans suivante détectée),
    /// on estime la fin à exactement 1 mois après le début de la période.
    private var effectivePeriodEnd: Date {
        let oneYearAhead = Calendar.current.date(byAdding: .year, value: 1, to: Date()) ?? Date()
        guard periodEnd > oneYearAhead else { return periodEnd }
        return Calendar.current.date(byAdding: .month, value: 1, to: periodStart) ?? Date()
    }

    /// Progression dans la période (0.0 → début, 1.0 → fin)
    private var periodProgress: Double {
        let end = effectivePeriodEnd
        let total = end.timeIntervalSince(periodStart)
        guard total > 0 else { return 0 }
        let elapsed = Date().timeIntervalSince(periodStart)
        return min(max(elapsed / total, 0), 1)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                if !CurveDesign.isActive { VStack(spacing: 4) {
                    Text(periodLabel)
                        .font(.headline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("\(Int(periodProgress * 100))% de la période écoulée")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12) }

                if statuses.isEmpty {
                    emptyState
                } else {
                    ForEach(statuses) { status in
                        BudgetCategoryCard(status: status, periodProgress: periodProgress)
                    }
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 12)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Budgets")
        .appPageHeader(reading, isMasked: prefs.maskAmounts)
        .onAppear { loadStatuses() }
    }

    private var reading: CurveReading? {
        guard !statuses.isEmpty else { return nil }
        let budget = statuses.reduce(0) { $0 + $1.budgetAmount }
        let spent = statuses.reduce(0) { $0 + $1.spentAmount }
        return CurveReading(label: spent > budget ? "Dépassé en tout" : "Reste sur tes budgets", value: abs(budget - spent).wholeEuros, figures: [
            CurveFigure(label: "Dépensé", value: spent.wholeEuros),
            CurveFigure(label: "Budget", value: budget.wholeEuros),
            CurveFigure(label: "Mois écoulé", value: "\(Int(periodProgress * 100)) %")
        ])
    }

    private func loadStatuses() {
        let currentYear = Calendar.current.component(.year, from: Date())
        let salaryContext = profileManager.modelContextForSalaryPeriodDetection
        let defaultsPid = profileManager.salaryPeriodSourceProfileId(for: profileManager.activeProfile)
        let allPeriods = SalaryDetection.periods(
            for: currentYear,
            from: salaryContext,
            salaryDay: salaryDay,
            defaultsProfileId: defaultsPid
        )
        
        let start: Date
        let end: Date
        let label: String
        
        if let currentP = allPeriods.first {
            start = currentP.start
            end = currentP.end
            label = currentP.label
        } else {
            // Fallback théorique si aucune donnée n'est présente
            start = Date().startOfSalaryPeriod(salaryDay: salaryDay)
            end = start.endOfSalaryPeriod(salaryDay: salaryDay)
            label = start.salaryPeriodLabel(salaryDay: salaryDay)
        }
        
        periodStart = start
        periodEnd = end
        periodLabel = label
        
        statuses = BudgetTracker.computeBudgetStatuses(
            context: modelContext,
            periodStart: start,
            periodEnd: end
        )
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "square.grid.2x2",
            title: "Aucun budget",
            subtitle: "Ajoute un budget à une catégorie depuis Réglages › Organisation & Budget › Catégories"
        )
    }
}

// MARK: - Carte budget par catégorie

private struct BudgetCategoryCard: View {
    let status: BudgetTracker.BudgetStatus
    let periodProgress: Double

    private var barColor: Color {
        if status.isOverBudget { return AppDesign.brickRed }
        if status.isNearLimit { return AppDesign.orange }
        return AppDesign.accent
    }

    private var statusIcon: String {
        if status.isOverBudget { return "exclamationmark.triangle.fill" }
        if status.isNearLimit { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }

    private var statusColor: Color {
        if status.isOverBudget { return AppDesign.brickRed }
        if status.isNearLimit { return AppDesign.orange }
        return AppDesign.emerald
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                        .fill(status.category.color.opacity(0.15))
                        .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                    Image(systemName: status.category.icon)
                        .font(.system(size: 16))
                        .foregroundStyle(status.category.color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.category.name)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    HStack(spacing: 4) {
                        Image(systemName: statusIcon)
                            .font(.caption2)
                            .foregroundStyle(statusColor)
                        Text(statusLabel)
                            .font(.caption)
                            .foregroundStyle(statusColor)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(status.spentAmount.currencyFormatted)
                        .font(.subheadline)
                        .fontWeight(.bold)
                        .foregroundStyle(barColor)
                    Text("/ \(status.budgetAmount.currencyFormatted)")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
            }

            // Barre de progression
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(barColor.opacity(0.15))
                        .frame(height: 8)

                    RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                        .fill(barColor)
                        .frame(width: min(geo.size.width * CGFloat(min(status.progress, 1.0)), geo.size.width), height: 8)

                    // Marqueur de progression dans la période
                    if periodProgress > 0 && periodProgress < 1 {
                        Rectangle()
                            .fill(AppDesign.titleColor.opacity(0.3))
                            .frame(width: 2, height: 14)
                            .offset(x: geo.size.width * CGFloat(periodProgress) - 1)
                    }
                }
            }
            .frame(height: 14)

            // Détails
            HStack {
                Text("Restant : \(status.remaining.currencyFormatted)")
                    .font(.caption)
                    .foregroundStyle(status.remaining >= 0 ? AppDesign.captionColor : AppDesign.brickRed)
                Spacer()
                Text("\(Int(status.progress * 100))%")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(barColor)
            }
        }
        .padding(AppDesign.cardPadding)
        .background(AppDesign.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
        .cardShadow()
    }

    private var statusLabel: String {
        if status.isOverBudget {
            return "Dépassé de \(abs(status.remaining).currencyFormatted)"
        }
        if status.isNearLimit {
            return "Attention — \(Int(status.progress * 100))% utilisé"
        }
        return "En bonne voie"
    }
}

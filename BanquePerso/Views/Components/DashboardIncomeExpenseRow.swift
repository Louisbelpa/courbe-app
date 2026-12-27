import SwiftUI

struct DashboardIncomeExpenseRow: View {
    let totalIncome: Double
    let totalExpenses: Double
    let dashTheme: AccentTheme
    let maskAmounts: Bool
    @Binding var showIncomesNavigation: Bool
    @Binding var showExpensesNavigation: Bool

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: AppSpacing.gridItem),
                GridItem(.flexible(), spacing: AppSpacing.gridItem)
            ],
            alignment: .leading,
            spacing: AppSpacing.gridItem
        ) {
            Button {
                HapticService.mediumTap()
                showIncomesNavigation = true
            } label: {
                summaryCard(
                    title: "Revenus",
                    amount: totalIncome,
                    icon: "arrow.down",
                    color: dashTheme.income
                )
            }
            .buttonStyle(.plain)

            Button {
                HapticService.mediumTap()
                showExpensesNavigation = true
            } label: {
                summaryCard(
                    title: "Dépenses",
                    amount: totalExpenses,
                    icon: "arrow.up",
                    color: AppDesign.expense
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func summaryCard(title: String, amount: Double, icon: String, color: Color, showPlaceholder: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.10))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(color)
                }
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
            }
            Text(showPlaceholder ? "—" : amount.currencyFormatted)
                .font(.title3)
                .fontWeight(.bold)
                .foregroundStyle(AppDesign.titleColor)
                .contentTransition(.numericText())
                .animation(AppMotion.easeLong, value: showPlaceholder ? -1 : amount)
                .blur(radius: maskAmounts && !showPlaceholder ? 12 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}

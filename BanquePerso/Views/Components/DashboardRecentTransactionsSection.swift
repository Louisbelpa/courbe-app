import SwiftUI

struct DashboardRecentTransactionsSection: View {
    let recentTransactions: [Transaction]
    let recurringChargeKeys: Set<String>
    let periodTransactions: [Transaction]
    let periodStart: Date
    let periodEnd: Date
    let useSalaryDates: Bool
    let salaryDay: Int
    let accentColor: Color
    @Binding var isExpanded: Bool
    @Binding var transactionToEdit: Transaction?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                HapticService.lightTap()
                withAnimation(AppMotion.easeShort) { isExpanded.toggle() }
            } label: {
                HStack {
                    Text("Dernières transactions")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                }
                .padding(AppDesign.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                if recentTransactions.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet.rectangle.portrait",
                        title: "Rien ici pour cette période",
                        subtitle: "Les transactions apparaîtront dès la prochaine synchronisation"
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(recentTransactions) { tx in
                            if tx.id != recentTransactions.first?.id {
                                Divider().padding(.leading, 56)
                            }
                            Button {
                                transactionToEdit = tx
                            } label: {
                                TransactionRowView(
                                    transaction: tx,
                                    forceRecurrentDisplay: tx.isForceRecurrentDisplay(recurringChargeKeys: recurringChargeKeys)
                                )
                                    .padding(.horizontal, AppDesign.cardPadding)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 8)

                    NavigationLink {
                        PeriodExpensesView(
                            transactions: periodTransactions,
                            periodStart: periodStart,
                            periodEnd: periodEnd,
                            useSalaryDates: useSalaryDates,
                            salaryDay: salaryDay,
                            recurringChargeKeys: recurringChargeKeys
                        )
                    } label: {
                        Text("Voir tout")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .appCard()
    }
}

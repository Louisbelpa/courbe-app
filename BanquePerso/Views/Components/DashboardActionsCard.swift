import SwiftUI

struct DashboardActionsCard: View {
    let vm: DashboardViewModel
    let profile: UserProfile
    let dashTheme: AccentTheme
    let maskAmounts: Bool
    let totalEpargneDisplay: Double
    let savingsGoalPercent: Int
    @Binding var showUpcomingSheet: Bool
    @Binding var epargneLastPeriodStart: Double
    @Binding var epargneLastPeriodEnd: Double
    @Environment(NavigationState.self) private var navigationState

    @Environment(ProfileManager.self) private var profileManager

    /// Compte joint : ses périodes suivent le salaire d'un autre profil.
    private var isSharedAccount: Bool {
        profileManager.salaryPeriodSourceProfileId(for: profile) != profile.id
    }

    var body: some View {
        VStack(spacing: 0) {
            actionRow(
                icon: "calendar",
                iconColor: AppDesign.warmGold,
                label: vm.upcomingOnCurrentAccount.isEmpty ? "Transactions à venir" : "\(vm.upcomingOnCurrentAccount.count) opération(s) à venir"
            ) {
                showUpcomingSheet = true
            }
            Divider().padding(.leading, 56)

            actionRowNav(
                icon: "arrow.triangle.2.circlepath",
                iconColor: vm.chargesCategoryColor,
                label: "Charges récurrentes"
            ) {
                ChargesView(accentTheme: dashTheme)
            }

            if isSharedAccount {
                Divider().padding(.leading, 56)
                actionRowNav(icon: "person.2.fill", iconColor: AppDesign.settingsPurple, label: "Qui doit combien") {
                    SharedAccountView(profile: profile)
                }
            }

            if profile.showEpargne {
                Divider().padding(.leading, 56)
                actionRowNav(
                    icon: "banknote",
                    iconColor: dashTheme.accent,
                    label: "Épargne · \(totalEpargneDisplay.currencyFormatted)"
                ) {
                    EpargneDetailView()
                }
            }

            if profile.showEpargne, savingsGoalPercent > 0, vm.selectedPeriodOffset == 0 {
                Divider().padding(.leading, 56)
                savingsGoalRow
            }
        }
        .padding(.vertical, 4)
        .appCard()
    }

    private var savingsGoalRow: some View {
        let goalAmount = vm.salaryAmountThisPeriod * Double(savingsGoalPercent) / 100.0
        let achieved = vm.savingsThisPeriod >= goalAmount && goalAmount > 0
        return Button {
            HapticService.mediumTap()
            epargneLastPeriodStart = vm.selectedPeriodStart.timeIntervalSince1970
            epargneLastPeriodEnd = vm.selectedPeriodEnd.timeIntervalSince1970
            navigationState.openEpargneCategory(periodStart: vm.selectedPeriodStart, periodEnd: vm.selectedPeriodEnd)
        } label: {
            SavingsGoalRowView(
                percent: savingsGoalPercent,
                savingsThisPeriod: vm.savingsThisPeriod,
                goalAmount: goalAmount,
                achieved: achieved,
                maskAmounts: maskAmounts,
                color: dashTheme.accent,
                masked: { $0.currencyFormatted }
            )
        }
        .buttonStyle(.plain)
    }

    private func actionRow(icon: String, iconColor: Color, label: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticService.mediumTap()
            action()
        } label: {
            actionRowContent(icon: icon, iconColor: iconColor, label: label)
        }
        .buttonStyle(.plain)
    }

    private func actionRowNav<Dest: View>(icon: String, iconColor: Color, label: String, @ViewBuilder destination: () -> Dest) -> some View {
        NavigationLink(destination: destination) {
            actionRowContent(icon: icon, iconColor: iconColor, label: label)
        }
        .buttonStyle(.plain)
    }

    private func actionRowContent(icon: String, iconColor: Color, label: String) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                    .fill(iconColor.opacity(0.10))
                    .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                Image(systemName: icon)
                    .font(.system(size: AppTypography.iconSizeSmall, weight: .medium))
                    .foregroundStyle(iconColor)
            }
            Text(label)
                .font(.subheadline)
                .foregroundStyle(AppDesign.bodyColor)
                .lineLimit(1)
                .blur(radius: maskAmounts && label.contains("€") ? 6 : 0)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.captionColor.opacity(0.5))
        }
        .padding(.horizontal, AppDesign.cardPadding)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

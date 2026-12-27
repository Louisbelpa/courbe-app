import SwiftUI

/// Carte de solde bancaire avec navigation de période
/// et bouton masquer/afficher les montants. Extraite de DashboardView.
struct BalanceCardView: View {
    let vm: DashboardViewModel
    @Binding var maskAmounts: Bool
    @Binding var showPeriodExpenses: Bool
    let onOpenCharges: () -> Void
    @Environment(ProfilePreferences.self) private var prefs
    @Environment(\.dashboardAccentTheme) private var dashboardAccentTheme

    private var cardTheme: AccentTheme {
        dashboardAccentTheme ?? prefs.currentTheme
    }

    /// Hauteur cible proche d’un quart d’écran téléphone (carte « héros »).
    private static let minCardHeight: CGFloat = 156
    /// Montant principal : suit la taille de texte choisie sur l'iPhone.
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = AppTypography.amountHeroSize

    /// Gradient d’accentuation : thème de la page dashboard (swipe multi-profils).
    private var cardGradient: LinearGradient {
        LinearGradient(
            colors: [cardTheme.accentFill, cardTheme.accentDark],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    private func masked(_ amount: Double) -> String {
        amount.currencyFormatted
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack {
                    Button {
                        if vm.selectedPeriodOffset < vm.maxHistoryOffset {
                            vm.selectedPeriodOffset += 1
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(AppDesign.onAccentSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    Spacer()
                }

                Text(vm.periodLabel)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                HStack(spacing: 0) {
                    Spacer()
                    Button {
                        withAnimation(AppMotion.easeMedium) {
                            maskAmounts.toggle()
                        }
                    } label: {
                        Image(systemName: maskAmounts ? "eye.slash.fill" : "eye.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(AppDesign.onAccentSecondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(maskAmounts ? "Afficher les montants" : "Masquer les montants")
                    Button {
                        if vm.selectedPeriodOffset > 0 {
                            vm.selectedPeriodOffset -= 1
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(vm.selectedPeriodOffset == 0 ? .white.opacity(0.3) : .white.opacity(0.9))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(vm.selectedPeriodOffset == 0)
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, AppDesign.horizontalPadding)

            Spacer(minLength: 4)

            Button {
                // Navigation vers les dépenses de la période.
                HapticService.selection()
                showPeriodExpenses = true
            } label: {
                VStack(spacing: 8) {
                    Text(vm.balanceLabel)
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                        .tracking(AppTypography.metricLabelTracking)

                    Text(masked(vm.displayBalance))
                        .font(.system(size: heroSize, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .blur(radius: maskAmounts ? 12 : 0)
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.45)
                        .lineLimit(1)
                        .animation(AppMotion.cardSpring, value: vm.displayBalance)

                    if !vm.isCurrentPeriod {
                        Text("(revenus − dépenses de la période)")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.onAccentSecondary)
                            .padding(.top, 2)
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            if vm.isCurrentPeriod {
                Button(action: onOpenCharges) { afterCharges }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Ouvre les charges")
            }

            if vm.isSyncingInBackground || vm.isShowingBalanceSyncSpinner {
                HStack(spacing: 4) {
                    WhiteSpinner()
                    Text("Synchronisation…")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                }
                .padding(.bottom, 16)
            } else {
                if let date = vm.lastSyncDate {
                    Text("Mise à jour : \(date.shortTimeLabel)")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.onAccentSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.minCardHeight, alignment: .center)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius)
                .fill(vm.displayBalance < 0 ? cardTheme.negativeGradient : cardGradient)
        )
        .cardShadow()
    }

    // MARK: - Solde après charges et budget par jour

    private var afterCharges: some View {
        let isLoading = vm.shouldShowProjectedBalanceSkeleton
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Après charges")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if vm.initialSyncDone, vm.projectedBalance < 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .opacity(isLoading ? 0 : 1)
                }
                Group {
                    if isLoading {
                        ProjectedBalanceAmountSkeleton(accent: .white)
                    } else {
                        Text(vm.initialSyncDone ? masked(vm.projectedBalance) : "—")
                            .font(AppTypography.sectionTotal)
                            .fontWeight(.bold)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .contentTransition(.numericText())
                            .animation(AppMotion.cardSpring, value: vm.projectedBalance)
                    }
                }
                .blur(radius: maskAmounts ? 12 : 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.onAccentSecondary)
            }
            if vm.initialSyncDone, let budget = vm.dailyBudget {
                Text(budgetText(budget))
                    .font(.footnote)
                    .foregroundStyle(AppDesign.onAccentSecondary)
                    .blur(radius: maskAmounts ? 6 : 0)
                    // La place reste prise pendant le recalcul : la page ne saute pas.
                    .opacity(isLoading ? 0 : 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.2)).frame(height: 0.5).padding(.horizontal, 16)
        }
        .contentShape(Rectangle())
    }

    private func budgetText(_ budget: DailyBudget) -> String {
        if budget.isSalaryLate { return "salaire attendu d'un jour à l'autre" }
        let date = SmartAlert.dayLabel(budget.nextSalary)
        return budget.available < 0
            ? "à découvert avant le salaire, vers le \(date)"
            : "soit \(budget.perDay.currencyFormatted) par jour jusqu'au \(date)"
    }
}

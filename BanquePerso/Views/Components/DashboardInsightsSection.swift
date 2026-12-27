import SwiftUI

/// Accueil : carte de solde, puis une ligne s'il y a des points à surveiller.
struct DashboardInsightsSection: View {
    let vm: DashboardViewModel
    let profile: UserProfile
    let dashTheme: AccentTheme
    @Binding var maskAmounts: Bool
    @Binding var showPeriodExpenses: Bool
    let onOpenCharges: () -> Void

    @State private var showAlerts = false
    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @State private var alerts: [SmartAlert] = []

    /// Tout ce qui peut changer les alertes. Seul le profil affiché calcule (toutes les pages vivent en même temps).
    private struct RefreshKey: Equatable {
        let isActive: Bool
        let isCurrentPeriod: Bool
        let transactions: Int
        let manualCharges: Int
        let balance: Double
        let lastSync: Date?
    }

    private var refreshKey: RefreshKey {
        RefreshKey(
            isActive: profileManager.activeProfile.id == profile.id,
            isCurrentPeriod: vm.isCurrentPeriod,
            transactions: appEventBus.transactionsChangedToken,
            manualCharges: appEventBus.manualChargesChangedToken,
            balance: vm.projectedBalance,
            lastSync: vm.lastSyncDate
        )
    }

    var body: some View {
        VStack(spacing: 16) {
            BalanceCardView(
                vm: vm,
                maskAmounts: $maskAmounts,
                showPeriodExpenses: $showPeriodExpenses,
                onOpenCharges: onOpenCharges
            )

            if vm.isCurrentPeriod, !alerts.isEmpty {
                Button {
                    HapticService.mediumTap()
                    showAlerts = true
                } label: {
                    SmartAlertsRow(alerts: alerts, theme: dashTheme)
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showAlerts) {
            SmartAlertsSheet(alerts: alerts, maskAmounts: maskAmounts, onDismiss: { dismiss($0) })
                .presentationDetents([.medium, .large])
        }
        .task(id: refreshKey) { await refreshAlerts() }
    }

    private func refreshAlerts() async {
        guard refreshKey.isActive, vm.isCurrentPeriod else { return }
        // Laisser l'accueil s'afficher et regrouper les changements d'une même synchro.
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return }

        SmartAlertStore.savePeriod(start: vm.selectedPeriodStart, nextSalary: vm.nextSalaryDate, profileId: profile.id)
        let overview = await RecurringOverview.load(container: profileManager.containerFor(profile), profileId: profile.id)
        guard !Task.isCancelled, vm.isCurrentPeriod else { return }
        let forecast = DashboardForecast(vm: vm, overview: overview, profileId: profile.id)
        let current = forecast.alerts()
        if current != alerts {
            withAnimation(AppMotion.easeShort) { alerts = current }
        }
    }

    private func dismiss(_ alert: SmartAlert) {
        HapticService.lightTap()
        SmartAlertStore.add([alert.id], to: .dismissed, profileId: profile.id)
        withAnimation(AppMotion.easeShort) { alerts.removeAll { $0.id == alert.id } }
        if alerts.isEmpty { showAlerts = false }
    }
}

/// Prévision de la période en cours et alertes de l'accueil (classique ou en courbe).
@MainActor
struct DashboardForecast {
    let vm: DashboardViewModel
    let overview: RecurringOverview
    let profileId: UUID
    let marks: ManualChargeMarks
    let forecast: RecurringForecast

    init(vm: DashboardViewModel, overview: RecurringOverview, profileId: UUID) {
        self.vm = vm
        self.overview = overview
        self.profileId = profileId
        marks = ManualChargeMarks.load(profileId: profileId, periodStart: vm.selectedPeriodStart)
        forecast = RecurringForecast(
            overview: overview,
            startingBalance: vm.upcomingBalance,
            nextSalary: vm.nextSalaryDate,
            periodStart: vm.selectedPeriodStart,
            horizon: vm.nextSalaryDate,
            marks: marks
        )
    }

    /// Alertes à afficher ; elles sont considérées comme vues, donc plus notifiées ensuite.
    func alerts() -> [SmartAlert] {
        let isFresh = vm.lastSyncDate.map { Date().timeIntervalSince($0) < 86_400 } ?? false
        let dismissed = SmartAlertStore.ids(.dismissed, profileId: profileId)
        let current = SmartAlert.evaluate(overview: overview, forecast: forecast, marks: marks, isFresh: isFresh)
            .filter { !dismissed.contains($0.id) }
        SmartAlertStore.add(current.map(\.id), to: .notified, profileId: profileId)
        return current
    }
}

private extension SmartAlert {
    var color: Color { kind == .lowBalance ? AppDesign.brickRed : AppDesign.orange }
}

private struct SmartAlertsRow: View {
    let alerts: [SmartAlert]
    let theme: AccentTheme

    private var color: Color {
        alerts.contains { $0.kind == .lowBalance } ? AppDesign.brickRed : AppDesign.orange
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(color)
            Text(alerts.count == 1 ? "1 point à surveiller" : "\(alerts.count) points à surveiller")
                .font(.subheadline)
                .foregroundStyle(AppDesign.titleColor)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.captionColor.opacity(0.5))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius).fill(theme.cardBackground))
        .contentShape(Rectangle())
    }
}

/// Liste des alertes, ouverte depuis l'accueil classique ou en courbe.
struct SmartAlertsSheet: View {
    let alerts: [SmartAlert]
    let maskAmounts: Bool
    let onDismiss: (SmartAlert) -> Void

    @Environment(\.dismiss) private var close

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(alerts) { row($0) }
                }
                .padding(AppDesign.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard()
                .padding(AppDesign.horizontalPadding)
            }
            .background(AppDesign.background)
            .navigationTitle("À surveiller")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { close() }
                }
            }
        }
    }

    private func row(_ alert: SmartAlert) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: alert.icon)
                .font(.system(size: AppTypography.iconSizeMedium))
                .foregroundStyle(alert.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.title)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.bodyColor)
                Text(alert.message)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 6 : 0)
            }
            Spacer(minLength: 0)
            Button {
                onDismiss(alert)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ne plus afficher")
        }
    }
}

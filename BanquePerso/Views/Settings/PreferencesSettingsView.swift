import SwiftUI
import SwiftData
import UIKit

struct PreferencesSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(ProfilePreferences.self) private var prefs
    @AppStorage(NotificationScheduler.userDefaultsKeyMorning) private var notificationsMorningEnabled = false
    @AppStorage(NotificationScheduler.userDefaultsKeyEvening) private var notificationsEveningEnabled = false
    @AppStorage(NotificationScheduler.userDefaultsKeyMorningTimeHour) private var notificationsMorningTimeHour: Int = 9
    @AppStorage(NotificationScheduler.userDefaultsKeyMorningTimeMinute) private var notificationsMorningTimeMinute: Int = 0
    @AppStorage(NotificationScheduler.userDefaultsKeyEveningTimeHour) private var notificationsEveningTimeHour: Int = 19
    @AppStorage(NotificationScheduler.userDefaultsKeyEveningTimeMinute) private var notificationsEveningTimeMinute: Int = 0
    @AppStorage(UserDefaultsKeys.curveDesign) private var curveDesign = true
    @State private var toastTheme: AccentTheme? = nil
    @State private var toastVisible = false

    private func timeLabel(hour: Int, minute: Int) -> String {
        "\(hour)h\(String(format: "%02d", minute))"
    }

    private func timeDate(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    var body: some View {
        @Bindable var bindablePrefs = prefs
        List {
            Group {
            // MARK: - S\u{00E9}curit\u{00E9}
            Section {
                HStack {
                    settingIcon(lockManager.biometricSystemImage, color: AppDesign.settingsBlue)
                    Toggle(isOn: Binding(
                        get: { lockManager.isEnabled },
                        set: { lockManager.isEnabled = $0 }
                    )) {
                        Text(lockManager.biometricSystemImage == "faceid" ? "Face ID" : "Touch ID")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                if lockManager.isEnabled {
                    Picker(selection: Binding(
                        get: { lockManager.lockTimeoutSeconds },
                        set: { lockManager.lockTimeoutSeconds = $0 }
                    )) {
                        ForEach(AppLockManager.availableTimeouts, id: \.seconds) { option in
                            Text(option.label).tag(option.seconds)
                        }
                    } label: {
                        HStack {
                            settingIcon("clock.fill", color: AppDesign.settingsBlue)
                            Text("D\u{00E9}lai de verrouillage")
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AppDesign.titleColor)
                        }
                    }
                }
            } header: {
                settingsSectionHeader("S\u{00E9}curit\u{00E9}")
            } footer: {
                let label = AppLockManager.availableTimeouts.first { $0.seconds == lockManager.lockTimeoutSeconds }?.label ?? "2 minutes"
                Text("Verrouillage au d\u{00E9}marrage et apr\u{00E8}s \(label) en arri\u{00E8}re-plan.")
            }

            // MARK: - Apparence
            Section {
                HStack {
                    settingIcon("chart.xyaxis.line", color: AppDesign.settingsPurple)
                    Toggle(isOn: Binding(get: { curveDesign }, set: {
                        AppDelegate.styleTabBar(isCurve: $0)
                        curveDesign = $0
                    })) {
                        Text("Affichage en courbe")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                Picker(selection: $bindablePrefs.appearanceMode) {
                    Text("Syst\u{00E8}me").tag(0)
                    Text("Clair").tag(1)
                    Text("Sombre").tag(2)
                } label: {
                    HStack {
                        settingIcon("circle.lefthalf.filled", color: AppDesign.settingsBlue)
                        Text("Th\u{00E8}me")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
                Picker(selection: Binding(
                    get: { CurrencyService.userCurrency },
                    set: { CurrencyService.userCurrency = $0 }
                )) {
                    ForEach(CurrencyService.CurrencyCode.allCases) { currency in
                        Text("\(currency.symbol) \(currency.name)").tag(currency)
                    }
                } label: {
                    HStack {
                        settingIcon("dollarsign.circle.fill", color: AppDesign.settingsTeal)
                        Text("Devise")
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppDesign.titleColor)
                    }
                }
            } header: {
                settingsSectionHeader("Apparence")
            } footer: {
                Text("« Système » suit le thème de l'appareil. Les taux de change sont mis à jour automatiquement.")
            }

            // MARK: - Couleur d'accentuation
            Section {
                ThemePickerGrid(themeRaw: $bindablePrefs.themeRaw) { newTheme in
                    toastTheme = newTheme
                    withAnimation(AppMotion.cardSpring) {
                        toastVisible = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        withAnimation(AppMotion.overlay) { toastVisible = false }
                    }
                }
            } header: {
                settingsSectionHeader("Couleur d'accentuation")
            } footer: {
                Text("La couleur est appliquée à tous les boutons, icônes actives et éléments interactifs de l'app.")
            }

            // MARK: - Notifications
            NotificationsSectionView(
                morningEnabled: $notificationsMorningEnabled,
                eveningEnabled: $notificationsEveningEnabled,
                morningHour: $notificationsMorningTimeHour,
                morningMinute: $notificationsMorningTimeMinute,
                eveningHour: $notificationsEveningTimeHour,
                eveningMinute: $notificationsEveningTimeMinute,
                modelContext: modelContext
            )

            }
        .appRowBackground()
        }
        .appListStyle()
        .scrollContentBackground(.hidden)
        .background(AppDesign.background)
        .navigationTitle("Préférences")
        .appPageHeader()
        .overlay(alignment: .bottom) {
            if toastVisible, let theme = toastTheme {
                IconChangeToast(theme: theme)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            guard notificationsMorningEnabled || notificationsEveningEnabled else { return }
            Task {
                let balances = await NotificationScheduler.refreshAllProfileBalances()
                guard !balances.isEmpty else { return }
                if notificationsMorningEnabled {
                    NotificationScheduler.scheduleBalanceMorning(balances: balances)
                }
                if notificationsEveningEnabled {
                    NotificationScheduler.scheduleBalanceEvening(balances: balances)
                }
            }
        }
    }
}

// MARK: - Grille de sélection de thème

private struct ThemePickerGrid: View {
    @Binding var themeRaw: String
    var onThemeChanged: ((AccentTheme) -> Void)? = nil

    var body: some View {
        let current = AccentTheme.resolve(themeRaw)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                settingIcon("paintpalette.fill", color: AppDesign.accentFill)
                Text("Couleur d'accentuation")
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppDesign.titleColor)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
                ForEach(AccentTheme.allCases) { theme in
                    ThemeCell(theme: theme, isSelected: current == theme) {
                        ThemeStore.current = theme
                        themeRaw = theme.rawValue
                        onThemeChanged?(theme)
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
}

private struct ThemeCell: View {
    let theme: AccentTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle()
                    .fill(theme.accentFill)
                    .frame(width: 18, height: 18)
                    .overlay(Circle().stroke(Color.white, lineWidth: isSelected ? 2 : 0).padding(2))
                    .overlay(Circle().stroke(theme.accentFill, lineWidth: isSelected ? 1.5 : 0))
                Text(theme.label)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? AppDesign.titleColor : AppDesign.captionColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                .fill(isSelected ? theme.accent.opacity(0.12) : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Section Notifications

private struct NotificationsSectionView: View {
    @Binding var morningEnabled: Bool
    @Binding var eveningEnabled: Bool
    @Binding var morningHour: Int
    @Binding var morningMinute: Int
    @Binding var eveningHour: Int
    @Binding var eveningMinute: Int
    let modelContext: ModelContext

    private func timeDate(hour: Int, minute: Int) -> Date {
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = hour; comps.minute = minute; comps.second = 0
        return Calendar.current.date(from: comps) ?? Date()
    }

    private func timeLabel(_ h: Int, _ m: Int) -> String { "\(h)h\(String(format: "%02d", m))" }

    var body: some View {
        Section {
            NotificationRow(
                icon: "bell.fill", iconColor: AppDesign.settingsSalmon,
                label: "Solde matin",
                enabled: $morningEnabled,
                hour: $morningHour, minute: $morningMinute,
                timeDate: timeDate,
                onEnable: {
                    Task {
                        let b = await NotificationScheduler.refreshAllProfileBalances()
                        NotificationScheduler.scheduleBalanceMorning(balances: b)
                    }
                },
                onDisable: { NotificationScheduler.cancelBalanceMorning() },
                onTimeChange: {
                    guard morningEnabled else { return }
                    Task {
                        let b = await NotificationScheduler.refreshAllProfileBalances()
                        NotificationScheduler.scheduleBalanceMorning(balances: b)
                    }
                }
            )
            NotificationRow(
                icon: "bell.badge.fill", iconColor: AppDesign.settingsBeige,
                label: "Solde soir",
                enabled: $eveningEnabled,
                hour: $eveningHour, minute: $eveningMinute,
                timeDate: timeDate,
                onEnable: {
                    Task {
                        let b = await NotificationScheduler.refreshAllProfileBalances()
                        NotificationScheduler.scheduleBalanceEvening(balances: b)
                    }
                },
                onDisable: { NotificationScheduler.cancelBalanceEvening() },
                onTimeChange: {
                    guard eveningEnabled else { return }
                    Task {
                        let b = await NotificationScheduler.refreshAllProfileBalances()
                        NotificationScheduler.scheduleBalanceEvening(balances: b)
                    }
                }
            )
            BillReminderRow(modelContext: modelContext)
            SmartAlertsRow()
        } header: {
            settingsSectionHeader("Notifications")
        } footer: {
            Text("Solde de tous les profils à \(timeLabel(morningHour, morningMinute)) / \(timeLabel(eveningHour, eveningMinute)). Rappels de factures avant les prélèvements récurrents. Alertes : hausse d'un abonnement, prélèvement manquant ou en double, solde bientôt négatif.")
        }
    }
}

private struct NotificationRow: View {
    let icon: String
    let iconColor: Color
    let label: String
    @Binding var enabled: Bool
    @Binding var hour: Int
    @Binding var minute: Int
    let timeDate: (Int, Int) -> Date
    let onEnable: () -> Void
    let onDisable: () -> Void
    let onTimeChange: () -> Void

    var body: some View {
        HStack {
            settingIcon(icon, color: iconColor)
            Text(label)
                .font(AppTypography.rowTitle)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            DatePicker("", selection: Binding(
                get: { timeDate(hour, minute) },
                set: { newValue in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                    hour = c.hour ?? hour
                    minute = c.minute ?? minute
                    onTimeChange()
                }
            ), displayedComponents: .hourAndMinute)
            .labelsHidden()
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.6)
            Toggle("", isOn: Binding(
                get: { enabled },
                set: { newValue in
                    enabled = newValue
                    if newValue { onEnable() } else { onDisable() }
                }
            ))
        }
    }
}

// MARK: - Toast changement d'icône

private struct IconChangeToast: View {
    let theme: AccentTheme

    var body: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(theme.accentFill)
                .frame(width: 36, height: 36)
                .overlay(
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white)
                )
                .shadow(color: theme.accent.opacity(0.4), radius: 6, x: 0, y: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text("Thème \(theme.label) appliqué")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Text("Couleurs mises à jour dans toute l'app")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
            }

            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                .fill(AppDesign.cardBackground)
                .shadow(color: .black.opacity(0.12), radius: 16, x: 0, y: 6)
        )
        .padding(.horizontal, 20)
    }
}

private struct SmartAlertsRow: View {
    @State private var isOn = SmartAlertStore.notificationsEnabled

    var body: some View {
        HStack {
            settingIcon("bell.badge.fill", color: AppDesign.settingsSalmon)
            Text("Alertes inhabituelles")
                .font(AppTypography.rowTitle)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
        }
        .onChange(of: isOn) { _, enabled in
            SmartAlertStore.notificationsEnabled = enabled
            if enabled { NotificationScheduler.requestAuthorization() }
        }
    }
}

private struct BillReminderRow: View {
    let modelContext: ModelContext

    var body: some View {
        HStack {
            settingIcon("calendar.badge.exclamationmark", color: AppDesign.settingsLavender)
            Text("Rappels de factures")
                .font(AppTypography.rowTitle)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            Toggle("", isOn: Binding(
                get: { BillReminderService.isEnabled },
                set: { newValue in
                    BillReminderService.isEnabled = newValue
                    if newValue { BillReminderService.scheduleReminders(context: modelContext) }
                    else { BillReminderService.removeAllReminders() }
                }
            ))
        }
        if BillReminderService.isEnabled {
            Picker(selection: Binding(
                get: { BillReminderService.daysBefore },
                set: { BillReminderService.daysBefore = $0 }
            )) {
                Text("1 jour avant").tag(1)
                Text("2 jours avant").tag(2)
                Text("3 jours avant").tag(3)
                Text("5 jours avant").tag(5)
                Text("7 jours avant").tag(7)
            } label: {
                HStack {
                    settingIcon("clock.badge.exclamationmark", color: AppDesign.settingsLavender)
                    Text("Délai de rappel")
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppDesign.titleColor)
                }
            }
        }
    }
}

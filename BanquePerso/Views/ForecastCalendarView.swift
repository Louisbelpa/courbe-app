import SwiftUI

/// Calendrier des prélèvements, remboursements et salaire à venir, avec le solde prévu chaque jour.
struct ForecastCalendarView: View {
    let profile: UserProfile
    let accentTheme: AccentTheme

    @Environment(ProfileManager.self) private var profileManager
    @Environment(AppEventBus.self) private var appEventBus
    @Environment(ProfilePreferences.self) private var prefs
    @State private var forecast: RecurringForecast?
    @State private var selectedDay: Date?

    private var maskAmounts: Bool { prefs.maskAmounts }
    private var vm: DashboardViewModel { DashboardViewModel.retainedViewModel(forProfileId: profile.id) }
    private let cal = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let forecast {
                    if !CurveDesign.isActive { lowestCard(forecast) }
                    monthGrid(forecast)
                    eventList(forecast)
                    Text("Montants réels aux dates habituelles. Tes achats du quotidien ne sont pas comptés. Une charge annuelle apparaît en entier à sa date, alors que le « solde après charges » n'en retire qu'un douzième par mois.")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ProgressView().padding(.top, 80)
                }
            }
            .padding(AppDesign.horizontalPadding)
        }
        .background(accentTheme.background.ignoresSafeArea())
        .navigationTitle("Calendrier")
        .appPageHeader(reading, values: forecast.map(curve) ?? [], isMasked: maskAmounts)
        .toolbarVisibility(.visible, for: .navigationBar)
        .task(id: appEventBus.transactionsChangedToken) { await load() }
    }

    private func load() async {
        let overview = await RecurringOverview.load(container: profileManager.containerFor(profile), profileId: profile.id)
        guard !Task.isCancelled else { return }
        let now = Date()
        let periodStart = vm.cachedSalaryDates.first ?? vm.selectedPeriodStart
        let nextSalary = vm.nextSalaryDate
        let fiveWeeks = cal.date(byAdding: .day, value: 35, to: cal.startOfDay(for: now)) ?? now
        let afterSalary = cal.date(byAdding: .day, value: 7, to: nextSalary) ?? nextSalary
        forecast = RecurringForecast(
            overview: overview,
            startingBalance: vm.upcomingBalance,
            nextSalary: nextSalary,
            periodStart: periodStart,
            horizon: max(fiveWeeks, afterSalary),
            marks: ManualChargeMarks.load(profileId: profile.id, periodStart: periodStart)
        )
    }

    // MARK: - Point le plus bas

    private func lowestPoint(_ forecast: RecurringForecast) -> (balance: Double, date: Date, isToday: Bool) {
        let lowest = forecast.lowestBeforeSalary
        // Sans échéance avant le salaire, ou si elles ne font que monter, le plus bas est le solde d'aujourd'hui.
        let isToday = (lowest?.balance ?? .infinity) >= forecast.startingBalance
        return (isToday ? forecast.startingBalance : (lowest?.balance ?? 0), isToday ? Date() : (lowest?.date ?? Date()), isToday)
    }

    private var reading: CurveReading? {
        guard let forecast else { return nil }
        let lowest = lowestPoint(forecast)
        return CurveReading(label: "Au plus bas avant ton salaire", value: lowest.balance.wholeEuros, figures: [
            CurveFigure(label: "Le", value: lowest.isToday ? "aujourd’hui" : CurveDates.short(lowest.date)),
            CurveFigure(label: "Salaire vers le", value: CurveDates.short(forecast.nextSalary))
        ])
    }

    /// Solde prévu, d'aujourd'hui à la dernière échéance.
    private func curve(_ forecast: RecurringForecast) -> [Double] {
        [forecast.startingBalance] + forecast.days.map(\.balance)
    }

    private func lowestCard(_ forecast: RecurringForecast) -> some View {
        let (balance, date, isToday) = lowestPoint(forecast)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Au plus bas avant ton salaire")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
            Text(balance.currencyFormatted)
                .font(AppTypography.fontAmountMedium)
                .foregroundStyle(balance < 0 ? AppDesign.brickRed : AppDesign.titleColor)
                .blur(radius: maskAmounts ? 12 : 0)
            Text("\(isToday ? "aujourd'hui" : "le \(SmartAlert.dayLabel(date))") · salaire attendu vers le \(SmartAlert.dayLabel(forecast.nextSalary))")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    // MARK: - Grille

    private var weekdaySymbols: [String] {
        var french = Calendar(identifier: .gregorian)
        french.locale = Locale(identifier: "fr_FR")
        let symbols = french.veryShortStandaloneWeekdaySymbols
        let offset = cal.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }

    /// Semaines entières couvrant d'aujourd'hui à la dernière échéance.
    private func gridDates(_ forecast: RecurringForecast) -> [Date] {
        let today = cal.startOfDay(for: Date())
        let minimumEnd = cal.date(byAdding: .day, value: 34, to: today) ?? today
        let end = max(minimumEnd, forecast.days.last?.date ?? minimumEnd)
        guard let first = cal.dateInterval(of: .weekOfYear, for: today)?.start,
              let last = cal.dateInterval(of: .weekOfYear, for: end)?.end else { return [] }
        let count = RecurrenceCalendar.days(from: first, to: last)
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: first) }
    }

    private func monthGrid(_ forecast: RecurringForecast) -> some View {
        let eventsByDay = Dictionary(uniqueKeysWithValues: forecast.days.map { ($0.date, $0.events) })
        let symbols = weekdaySymbols
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(symbols.indices, id: \.self) { index in
                    Text(symbols[index])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(gridDates(forecast), id: \.self) { date in
                    dayCell(date, events: eventsByDay[date] ?? [], isNegative: forecast.balance(on: date) < 0)
                }
            }
        }
        .padding(12)
        .appCard()
    }

    private func dayCell(_ date: Date, events: [RecurringForecast.Event], isNegative: Bool) -> some View {
        let isPast = date < cal.startOfDay(for: Date())
        let isSelected = selectedDay == date
        let number = cal.component(.day, from: date)
        return Button {
            HapticService.lightTap()
            withAnimation(AppMotion.listSegment) { selectedDay = isSelected ? nil : date }
        } label: {
            VStack(spacing: 3) {
                Text(number == 1 ? date.formatted(.dateTime.month(.abbreviated).locale(Locale(identifier: "fr_FR"))) : "\(number)")
                    .font(.system(number == 1 ? .caption2 : .subheadline, design: .rounded, weight: cal.isDateInToday(date) ? .bold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(isPast ? AppDesign.captionColor.opacity(0.4) : cal.isDateInToday(date) ? accentTheme.accent : AppDesign.bodyColor)
                HStack(spacing: 3) {
                    ForEach(events.prefix(3)) { event in
                        Circle()
                            .fill(event.amount < 0 ? AppDesign.orange : AppDesign.emerald)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                    .fill(isSelected ? accentTheme.accent.opacity(0.18) : !isPast && isNegative ? AppDesign.brickRed.opacity(0.12) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(events.isEmpty)
        .accessibilityLabel("\(SmartAlert.dayLabel(date)), \(events.count) opération(s)")
    }

    // MARK: - Liste

    @ViewBuilder
    private func eventList(_ forecast: RecurringForecast) -> some View {
        let days = selectedDay.map { day in forecast.days.filter { $0.date == day } } ?? forecast.days
        if days.isEmpty {
            Text("Aucune échéance prévue. Marque tes charges comme récurrentes pour les voir ici.")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .multilineTextAlignment(.center)
                .padding(24)
        } else {
            VStack(spacing: 12) {
                ForEach(days) { day in
                    dayCard(day)
                }
            }
        }
    }

    private func dayCard(_ day: RecurringForecast.Day) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR"))))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Spacer()
                Text("Solde \(day.balance.currencyFormatted)")
                    .font(.caption)
                    .foregroundStyle(day.balance < 0 ? AppDesign.brickRed : AppDesign.captionColor)
                    .blur(radius: maskAmounts ? 6 : 0)
            }
            ForEach(day.events) { event in
                HStack(spacing: 12) {
                    Image(systemName: event.icon)
                        .font(.system(size: AppTypography.iconSizeSmall))
                        .foregroundStyle(event.colorHex.flatMap { Color(hex: $0) } ?? accentTheme.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.name)
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.bodyColor)
                            .lineLimit(1)
                        if event.isLate {
                            Text("Attendu, pas encore passé")
                                .font(.caption)
                                .foregroundStyle(AppDesign.orange)
                        }
                    }
                    Spacer()
                    Text((event.amount > 0 ? "+" : "") + event.amount.currencyFormatted)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(event.amount > 0 ? AppDesign.emerald : AppDesign.bodyColor)
                        .blur(radius: maskAmounts ? 8 : 0)
                }
            }
        }
        .padding(16)
        .appCard()
    }
}

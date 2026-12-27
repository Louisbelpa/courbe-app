import SwiftUI

// MARK: - Formatteurs partagés

/// Formatteurs de date partagés entre les vues de détail de transactions.
enum SharedFormatters {
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM"; return f
    }()
}

// MARK: - Ligne catégorie (icône, nom, % • N transactions, montant, budget, chevron)

struct CategoryListRow: View {
    let icon: String
    let color: Color
    let name: String
    let percent: Double
    let count: Int
    let amount: Double
    var budgetAmount: Double? = nil
    var maskAmounts: Bool = false
    var showsChevron: Bool = true

    private var budgetRatio: Double? {
        guard let budget = budgetAmount, budget > 0 else { return nil }
        return amount / budget
    }

    private var budgetBarColor: Color {
        guard let ratio = budgetRatio else { return color }
        if ratio >= 1.0 { return AppDesign.brickRed }
        if ratio >= 0.8 { return AppDesign.orange }
        return color
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: AppDesign.iconCornerRadius)
                        .fill(color.opacity(0.15))
                        .frame(width: AppDesign.iconBackgroundSize, height: AppDesign.iconBackgroundSize)
                    Image(systemName: icon)
                        .font(.system(size: AppTypography.iconSizeSmall))
                        .foregroundStyle(color)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                    Text("\(percent > 0 && percent < 1 ? "< 1" : String(format: "%.0f", percent))% • \(count) transaction\(count > 1 ? "s" : "")")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(amount.currencyFormatted)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                        .blur(radius: maskAmounts ? 6 : 0)
                    if let budget = budgetAmount, budget > 0 {
                        Text("sur \(budget.currencyFormatted)")
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                            .blur(radius: maskAmounts ? 6 : 0)
                    }
                }
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                }
            }
            if let budget = budgetAmount, budget > 0, let ratio = budgetRatio {
                VStack(spacing: 4) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(budgetBarColor.opacity(0.12))
                                .frame(height: 6)
                            RoundedRectangle(cornerRadius: AppDesign.smallCornerRadius)
                                .fill(budgetBarColor)
                                .frame(width: geo.size.width * CGFloat(min(ratio, 1.0)), height: 6)
                        }
                    }
                    .frame(height: 6)

                    HStack {
                        Text("\(Int(min(ratio, 9.99) * 100))%")
                            .font(.caption2)
                            .fontWeight(.semibold)
                            .foregroundStyle(budgetBarColor)
                        Spacer()
                        if ratio >= 1.0 {
                            Text("Dépassé de \(abs(budget - amount).currencyFormatted)")
                                .font(.caption2)
                                .foregroundStyle(AppDesign.brickRed)
                        } else {
                            Text("\((budget - amount).currencyFormatted) restant")
                                .font(.caption2)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                    }
                }
                .padding(.leading, 56)
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Ligne catégorie dépense

struct ExpenseCategoryRow: View {
    let category: Category
    let amount: Double
    let count: Int
    let periodStart: Date
    let periodEnd: Date
    let categoryTransactions: [Transaction]
    let totalExpenses: Double
    var maskAmounts: Bool = false
    var recurringSeriesIds: Set<UUID> = []
    var selectionMode: Bool = false
    var isSelected: Bool = false
    var onToggleSelection: (() -> Void)? = nil

    private var listRow: some View {
        CategoryListRow(
            icon: category.icon,
            color: category.color,
            name: category.name,
            percent: totalExpenses > 0 ? amount / totalExpenses * 100 : 0,
            count: count,
            amount: amount,
            budgetAmount: category.budgetAmount,
            maskAmounts: maskAmounts,
            showsChevron: !selectionMode
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    var body: some View {
        if selectionMode {
            Button {
                onToggleSelection?()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isSelected ? AppDesign.accent : AppDesign.captionColor.opacity(0.6))
                    listRow
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                CategoryPeriodDetailView(
                    periodStart: periodStart,
                    periodEnd: periodEnd,
                    category: category,
                    transactions: categoryTransactions,
                    recurringSeriesIds: recurringSeriesIds
                )
            } label: {
                listRow
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Ligne source de revenu

struct IncomeSourceRow: View {
    let source: IncomeSource
    let amount: Double
    let count: Int
    let periodStart: Date
    let periodEnd: Date
    let sourceTransactions: [Transaction]
    let totalIncomes: Double
    var maskAmounts: Bool = false

    var body: some View {
        NavigationLink {
            IncomeSourcePeriodDetailView(
                periodStart: periodStart,
                periodEnd: periodEnd,
                source: source,
                transactions: sourceTransactions
            )
        } label: {
            CategoryListRow(
                icon: source.icon,
                color: AppDesign.accent,
                name: source.label,
                percent: totalIncomes > 0 ? amount / totalIncomes * 100 : 0,
                count: count,
                amount: amount,
                maskAmounts: maskAmounts
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Sheet choix de la période (grille années / mois)

struct PeriodPickerSheet: View {
    let salaryDay: Int
    let currentStart: Date
    let currentEnd: Date
    let availableMonthKeys: Set<String>
    let onSelectPeriod: (Date, Date) -> Void
    let onDismiss: () -> Void

    private let cal = Calendar.current
    private let availableYears: [Int] = {
        let y = Calendar.current.component(.year, from: Date())
        return [y - 2, y - 1, y]
    }()

    @State private var selectedYear: Int = Calendar.current.component(.year, from: Date())

    private static let abbrevFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "MMM"
        return f
    }()

    private static let keyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f
    }()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Année", selection: $selectedYear) {
                    ForEach(availableYears, id: \.self) { year in
                        Text(String(year)).tag(year)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)

                Divider()

                let yearHasData = availableYears.contains(selectedYear) &&
                    availableMonthKeys.contains(where: { $0.hasPrefix(String(selectedYear)) })
                Button {
                    onSelectPeriod(startOfYear(selectedYear), startOfYear(selectedYear + 1))
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                                .fill(isYearSelected ? AppDesign.accentFill : AppDesign.accent.opacity(0.1))
                                .frame(width: 36, height: 36)
                            Image(systemName: "calendar")
                                .font(.system(size: AppTypography.iconSizeMedium, weight: .medium))
                                .foregroundStyle(isYearSelected ? .white : AppDesign.accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Année \(String(selectedYear)) complète")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(AppDesign.titleColor)
                            Text(yearHasData ? "Janvier → Décembre" : "Aucune donnée")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        Spacer()
                        if isYearSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppDesign.accent)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)

                Divider()

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                    spacing: 10
                ) {
                    ForEach(1...12, id: \.self) { month in
                        monthCell(month: month)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)

                Spacer()
            }
            .background(AppDesign.background.ignoresSafeArea())
            .navigationTitle("Choisir la période")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { onDismiss() }
                }
            }
            .onAppear {
                let y = cal.component(.year, from: currentStart)
                if availableYears.contains(y) { selectedYear = y }
            }
        }
    }

    @ViewBuilder
    private func monthCell(month: Int) -> some View {
        let firstOfMonth = cal.date(from: DateComponents(year: selectedYear, month: month, day: 1)) ?? Date()
        let key        = Self.keyFormatter.string(from: firstOfMonth)
        let hasData    = availableMonthKeys.contains(key)
        let periodStart: Date = {
            if salaryDay == 1 { return firstOfMonth }
            let lastDay = cal.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 28
            return cal.date(from: DateComponents(
                year: selectedYear, month: month, day: min(salaryDay, lastDay)
            )) ?? firstOfMonth
        }()
        let periodEnd   = periodStart.endOfSalaryPeriod(salaryDay: salaryDay)
        let isSelected  = cal.isDate(periodStart, equalTo: currentStart, toGranularity: .day)
                       && !isYearSelected
        let isFuture   = periodStart > Date()
        let abbrev     = Self.abbrevFormatter.string(from: firstOfMonth).capitalized

        Button {
            if hasData {
                onSelectPeriod(periodStart, periodEnd)
            }
        } label: {
            VStack(spacing: 5) {
                Text(abbrev)
                    .font(.subheadline)
                    .fontWeight(isSelected ? .bold : .regular)
                Circle()
                    .fill(isSelected ? Color.white.opacity(0.9) : hasData ? AppDesign.accent : Color.clear)
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius)
                    .fill(isSelected
                          ? AppDesign.accentFill
                          : hasData
                          ? AppDesign.accent.opacity(0.10)
                          : AppDesign.cardBackground.opacity(0.6))
            )
            .foregroundStyle(
                isSelected ? .white
                : isFuture ? AppDesign.captionColor.opacity(0.35)
                : hasData  ? AppDesign.titleColor
                : AppDesign.captionColor
            )
        }
        .disabled(isFuture || !hasData)
    }

    private var isYearSelected: Bool {
        let ys = startOfYear(selectedYear)
        let ye = startOfYear(selectedYear + 1)
        return cal.isDate(currentStart, equalTo: ys, toGranularity: .day)
            && cal.isDate(currentEnd,   equalTo: ye, toGranularity: .day)
    }

    private func startOfYear(_ year: Int) -> Date {
        var c = DateComponents(); c.year = year; c.month = 1; c.day = 1
        return cal.date(from: c) ?? Date()
    }
}

// MARK: - Calendar helper

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        dateInterval(of: .month, for: date)!.start
    }
}

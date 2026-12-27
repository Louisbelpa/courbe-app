import Foundation

enum DashboardPeriodManager {
    static func maxHistoryOffset(useSalaryDates: Bool, selectedPeriodOffset: Int, cachedSalaryDates: [Date]) -> Int {
        guard useSalaryDates else { return selectedPeriodOffset }
        return max(0, cachedSalaryDates.count - 1)
    }

    static func selectedPeriodStart(
        useSalaryDates: Bool,
        selectedPeriodOffset: Int,
        cachedSalaryDates: [Date],
        salaryDay: Int
    ) -> Date {
        if useSalaryDates {
            let maxOffset = maxHistoryOffset(
                useSalaryDates: useSalaryDates,
                selectedPeriodOffset: selectedPeriodOffset,
                cachedSalaryDates: cachedSalaryDates
            )
            if selectedPeriodOffset <= maxOffset {
                return cachedSalaryDates[selectedPeriodOffset]
            }
            guard let oldest = cachedSalaryDates.last else {
                return Date().startOfSalaryPeriod(salaryDay: salaryDay)
            }
            let extra = selectedPeriodOffset - (cachedSalaryDates.count - 1)
            return Calendar.current.date(byAdding: .month, value: -extra, to: oldest) ?? oldest
        }

        var start = Date().startOfSalaryPeriod(salaryDay: salaryDay)
        for _ in 0..<selectedPeriodOffset {
            start = Calendar.current.date(byAdding: .month, value: -1, to: start) ?? start
        }
        return start
    }

    static func selectedPeriodEnd(
        useSalaryDates: Bool,
        selectedPeriodOffset: Int,
        selectedPeriodStart: Date,
        cachedSalaryDates: [Date],
        salaryDay: Int
    ) -> Date {
        if useSalaryDates {
            let maxOffset = maxHistoryOffset(
                useSalaryDates: useSalaryDates,
                selectedPeriodOffset: selectedPeriodOffset,
                cachedSalaryDates: cachedSalaryDates
            )
            if selectedPeriodOffset <= maxOffset {
                if selectedPeriodOffset == 0 {
                    return Date.distantFuture
                }
                return cachedSalaryDates[selectedPeriodOffset - 1]
            }
            return Calendar.current.date(byAdding: .month, value: 1, to: selectedPeriodStart) ?? selectedPeriodStart
        }
        return selectedPeriodStart.endOfSalaryPeriod(salaryDay: salaryDay)
    }

    static func periodDurationInMonths(periodStart: Date, periodEnd: Date) -> Double {
        let days = periodEnd.timeIntervalSince(periodStart) / (24 * 3600)
        return max(1.0 / 12.0, days / 30.0)
    }
}

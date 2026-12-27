import Foundation

// MARK: - Jour du salaire (1-31). Stocké dans UserDefaults par profil.
// Si 1 = mois calendaire (1er à fin du mois). Sinon période du [salaryDay] au [salaryDay-1] du mois suivant.
enum SalaryDay {
    /// Ancienne clé globale (migration une fois vers `salaryDay_<uuid>`).
    static let userDefaultsKey = "salaryDay"

    static func storageKey(for profileId: UUID) -> String {
        ProfileStore.defaultsKey("salaryDay", profileId: profileId)
    }

    static func read(for profileId: UUID) -> Int {
        let v = UserDefaults.standard.integer(forKey: storageKey(for: profileId))
        return (v >= 1 && v <= 31) ? v : 1
    }

    static func write(_ value: Int, for profileId: UUID) {
        UserDefaults.standard.set(max(1, min(31, value)), forKey: storageKey(for: profileId))
    }

    /// Copie l’ancienne valeur globale vers chaque profil puis supprime la clé globale.
    static func migrateGlobalSalaryDayIfNeeded(profiles: [UserProfile]) {
        let ud = UserDefaults.standard
        guard ud.object(forKey: userDefaultsKey) != nil else { return }
        let raw = ud.integer(forKey: userDefaultsKey)
        let effective = (raw >= 1 && raw <= 31) ? raw : 1
        for p in profiles {
            let key = storageKey(for: p.id)
            if ud.object(forKey: key) == nil {
                ud.set(effective, forKey: key)
            }
        }
        ud.removeObject(forKey: userDefaultsKey)
    }
}

// MARK: - Début et fin de la période "mois" basée sur le jour du salaire
extension Date {
    /// Premier jour de la période contenant cette date (inclus).
    /// Ex. salaryDay 25, date 28 févr. → 25 févr. ; date 10 févr. → 25 janv.
    func startOfSalaryPeriod(salaryDay: Int) -> Date {
        let cal = Calendar.current
        let day = cal.component(.day, from: self)
        let target: Date
        if salaryDay == 1 {
            return cal.dateInterval(of: .month, for: self)!.start
        }
        if day >= salaryDay {
            target = self
        } else {
            target = cal.date(byAdding: .month, value: -1, to: self)!
        }
        var comps = cal.dateComponents([.year, .month], from: target)
        comps.day = min(salaryDay, cal.range(of: .day, in: .month, for: target)!.count)
        comps.hour = 0
        comps.minute = 0
        comps.second = 0
        return cal.date(from: comps)!
    }

    /// Fin de la période (exclus) : début de la période suivante.
    func endOfSalaryPeriod(salaryDay: Int) -> Date {
        let cal = Calendar.current
        let start = startOfSalaryPeriod(salaryDay: salaryDay)
        return cal.date(byAdding: .month, value: 1, to: start)!
    }

    /// Début de la période suivante (pour "mois suivant").
    func nextSalaryPeriodStart(salaryDay: Int) -> Date {
        let cal = Calendar.current
        let start = startOfSalaryPeriod(salaryDay: salaryDay)
        return cal.date(byAdding: .month, value: 1, to: start)!
    }

    /// Début de la période précédente.
    func previousSalaryPeriodStart(salaryDay: Int) -> Date {
        let cal = Calendar.current
        let start = startOfSalaryPeriod(salaryDay: salaryDay)
        return cal.date(byAdding: .month, value: -1, to: start)!
    }

    /// Libellé court de la période, ex. "25 janv. - 24 févr. 2026"
    func salaryPeriodLabel(salaryDay: Int) -> String {
        let start = startOfSalaryPeriod(salaryDay: salaryDay)
        let end = endOfSalaryPeriod(salaryDay: salaryDay)
        if salaryDay == 1 {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "fr_FR")
            fmt.dateFormat = "MMMM yyyy"
            return fmt.string(from: start).capitalized
        }
        return Date.periodLabel(start: start, endExclusive: end)
    }
}

extension Date {
    /// Libellé d’une période [start, endExclusive), ex. "25 janv. - 24 févr. 2026"
    static func periodLabel(start: Date, endExclusive: Date) -> String {
        let cal = Calendar.current
        let endDay = cal.date(byAdding: .day, value: -1, to: endExclusive) ?? start
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.dateFormat = "d MMM"
        let startStr = fmt.string(from: start)
        let endStr = fmt.string(from: endDay)
        let year = cal.component(.year, from: start)
        return "\(startStr) - \(endStr) \(year)"
    }

    /// Mois pour lequel on vit sur cette période (ex. salaire du 24 févr. → on vit en mars).
    /// Retourne le dernier jour de la période (exclu) - 1 jour = mois « vivu ».
    static func livingMonthLabel(periodStart: Date, periodEndExclusive: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.dateFormat = "MMMM yyyy"
        return fmt.string(from: periodStart).capitalized
    }

    /// Court libellé pour « salaire du X » (ex. "24 févr.")
    static func salaryDateShortLabel(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "fr_FR")
        fmt.dateFormat = "d MMM"
        return fmt.string(from: date)
    }
}

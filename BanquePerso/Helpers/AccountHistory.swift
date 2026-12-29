import Foundation

/// Solde d'un compte jour par jour, reconstitué en remontant depuis son solde actuel : les opérations importées ne
/// remontent qu'à la première synchro, leur somme n'est donc jamais le solde du compte.
enum AccountHistory {
    struct Movement {
        let date: Date
        /// Positif quand l'argent arrive sur le compte.
        let amount: Double
    }

    private static let maxPoints = 180

    /// - Parameters:
    ///   - movements: opérations déjà comptées dans le solde (ni en attente, ni à venir).
    ///   - start: premier jour voulu ; nil pour remonter à la première opération.
    static func points(balance: Double, movements: [Movement], from start: Date?, now: Date = Date()) -> [EvolutionChartPoint] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var byDay: [Date: Double] = [:]
        for movement in movements {
            let day = cal.startOfDay(for: movement.date)
            if day <= today { byDay[day, default: 0] += movement.amount }
        }
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let first = min(yesterday, cal.startOfDay(for: start ?? byDay.keys.min() ?? yesterday))

        var points: [EvolutionChartPoint] = []
        var day = today
        var value = balance
        while day >= first {
            points.append(EvolutionChartPoint(date: day, value: (value * 100).rounded() / 100))
            value -= byDay[day] ?? 0
            guard let previous = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        // Aujourd'hui, premier de la liste ici, est toujours gardé.
        let step = max(1, Int((Double(points.count) / Double(maxPoints)).rounded(.up)))
        return points.enumerated().filter { $0.offset % step == 0 }.map(\.element).reversed()
    }
}

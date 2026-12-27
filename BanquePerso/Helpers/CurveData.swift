import Foundation

// MARK: - Tracé

/// Transforme quelques valeurs (une par jour ou par mois) en courbe douce, sans dépasser les valeurs réelles.
enum CurveSampler {
    static let count = 96

    /// - Parameter softened: adoucit les marches d'escalier d'un solde qui change d'un jour à l'autre.
    static func samples(_ raw: [Double], softened: Bool = false) -> [Double] {
        guard raw.count > 1 else { return Array(repeating: raw.first ?? 0, count: count + 1) }
        let n = raw.count
        let values = softened
            ? raw.indices.map { $0 > 0 && $0 < n - 2 ? (raw[$0 - 1] + 2 * raw[$0] + raw[$0 + 1]) / 4 : raw[$0] }
            : raw
        let slopes = zip(values.dropFirst(), values).map { $0 - $1 }
        // Pente nulle à chaque sommet : la courbe ne dépasse jamais les valeurs réelles.
        let tangents = values.indices.map { index -> Double in
            if index == 0 { return slopes[0] }
            if index == n - 1 { return slopes[n - 2] }
            let before = slopes[index - 1], after = slopes[index]
            return before * after <= 0 ? 0 : 2 * before * after / (before + after)
        }
        return (0...count).map { step in
            let x = Double(step) / Double(count) * Double(n - 1)
            let i = min(n - 2, Int(x))
            let t = x - Double(i), t2 = t * t, t3 = t2 * t
            return values[i] * (2 * t3 - 3 * t2 + 1) + tangents[i] * (t3 - 2 * t2 + t)
                + values[i + 1] * (3 * t2 - 2 * t3) + tangents[i + 1] * (t3 - t2)
        }
    }

    /// Limite un montant très au-dessus des autres (le salaire), pour que le reste garde sa hauteur.
    static func capped(_ values: [Double], at index: Int?) -> [Double] {
        guard let index, values.indices.contains(index), values.count > 2 else { return values }
        let others = values.enumerated().filter { $0.offset != index }.map(\.element)
        guard let low = others.min(), let high = others.max(), values[index] > high else { return values }
        // Mois presque plat : garder un quart de la hauteur réelle, sinon quelques euros feraient une montagne.
        let top = max(high + (high - low) * 0.12, low + (values[index] - low) * 0.25)
        var result = values
        result[index] = min(values[index], top)
        return result
    }

    /// Hauteur de la courbe à une position horizontale (0 à gauche, 1 à droite).
    static func value(_ samples: [Double], at fraction: Double) -> Double {
        guard samples.count > 1 else { return samples.first ?? 0 }
        let x = max(0, min(1, fraction)) * Double(samples.count - 1)
        let i = min(samples.count - 2, Int(x))
        return samples[i] + (samples[i + 1] - samples[i]) * (x - Double(i))
    }
}

// MARK: - Jour sous le doigt

enum CurveScrub {
    /// Demi-largeur de la zone d'aujourd'hui, en points : un jour seul est trop étroit pour y revenir au doigt.
    private static let homeReach = 26.0
    /// En plus, une fois dessus : il faut bouger franchement pour le quitter.
    private static let homeHold = 12.0
    /// Vitesse d'un geste vif, en points par seconde.
    private static let flick = 250.0

    /// Aujourd'hui (`home`) « accroche » le doigt ; les autres jours se partagent la place restante et restent tous accessibles.
    /// - Parameter isHeld: le doigt glisse et se trouve déjà sur aujourd'hui.
    static func index(at x: Double, width: Double, count: Int, home: Int?, isHeld: Bool = false) -> Int {
        guard count > 1, width > 0 else { return 0 }
        let last = Double(count - 1), step = width / last
        let x = min(width, max(0, x))
        guard let home, (0..<count).contains(home) else { return Int((x / step).rounded()) }
        let center = Double(home) * step
        let reach = max(step / 2, homeReach)
        // Jamais plus de la moitié de la place d'un côté : il en faut pour les autres jours.
        let left = center - min(reach, center / 2)
        let right = center + min(reach, (width - center) / 2)
        if isHeld, x > min(left, max(left - homeHold, 6)), x < max(right, min(right + homeHold, width - 6)) { return home }
        if x < left { return min(home - 1, Int((x / left * (Double(home) - 0.5)).rounded())) }
        if x > right {
            let rest = last - Double(home) - 0.5
            return max(home + 1, Int((last - (width - x) / (width - right) * rest).rounded()))
        }
        return home
    }

    /// Un geste vif parti d'ailleurs et qui atteint ou dépasse aujourd'hui s'y arrête.
    static func stops(on home: Int, from start: Double, to end: Double, velocity: Double, width: Double, count: Int) -> Bool {
        guard count > 1, abs(velocity) > flick else { return false }
        let center = Double(home) * width / Double(count - 1)
        guard abs(start - center) > homeReach, (center - start) * velocity > 0 else { return false }
        // Là où le doigt serait allé sur sa lancée.
        let landing = end + velocity * 0.1
        return velocity > 0 ? landing > center - homeReach : landing < center + homeReach
    }
}

// MARK: - Solde jour par jour

/// Solde de chaque jour, du début de la période au prochain salaire : opérations passées à gauche d'aujourd'hui, prévues à droite.
/// Le dernier jour avant le salaire vaut toujours le « solde après charges » de l'accueil.
struct BalanceTimeline: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        enum Kind: Sendable { case past, pending, charge, refund, salary }
        let id: String
        var transactionId: UUID?
        let day: Int
        let title: String
        let detail: String
        /// Négatif pour une dépense.
        let amount: Double
        let kind: Kind
        /// Exclue des totaux, mais l'argent a bien bougé sur le compte.
        var isHidden = false
        /// Date donnée par la banque, quand `day` a dû être décalé après aujourd'hui.
        var date: Date?
    }

    struct Past: Sendable {
        let id: UUID
        let date: Date
        let title: String
        let detail: String
        let amount: Double
        var isHidden = false
    }

    struct Expected: Sendable {
        let id: String
        var transactionId: UUID?
        let title: String
        /// `nil` : le jour attendu est indiqué.
        var detail: String?
        let amount: Double
        /// `nil` : date inconnue, placée la veille du salaire.
        let date: Date?
        let kind: Item.Kind
    }

    let start: Date
    let today: Int
    /// Jour du prochain salaire.
    let end: Int
    let balances: [Double]
    let items: [Item]
    let afterCharges: Double
    /// Mois terminé : `today` et `end` sont alors son dernier jour.
    let isPast: Bool

    static let gapId = "ecart"
    private static let maxDays = 62

    init(
        start periodStart: Date,
        nextSalary: Date,
        now: Date = Date(),
        balance: Double,
        afterCharges: Double,
        past: [Past],
        expected: [Expected],
        salaryAmount: Double?
    ) {
        let cal = Calendar.current
        let nowDay = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: nowDay) ?? nowDay
        // Salaire en retard : on le suppose pour demain.
        let last = max(cal.startOfDay(for: nextSalary), tomorrow)
        var first = min(cal.startOfDay(for: periodStart), nowDay)
        if RecurrenceCalendar.days(from: first, to: last) > Self.maxDays {
            first = min(nowDay, cal.date(byAdding: .day, value: -Self.maxDays, to: last) ?? first)
        }
        let today = RecurrenceCalendar.days(from: first, to: nowDay)
        let end = RecurrenceCalendar.days(from: first, to: last)
        let firstExpectedDay = today + 1
        let lastExpectedDay = max(firstExpectedDay, end - 1)

        var items = past.compactMap { operation -> Item? in
            let day = RecurrenceCalendar.days(from: first, to: operation.date)
            guard day >= 0, day <= today else { return nil }
            return Item(
                id: operation.id.uuidString, transactionId: operation.id, day: day,
                title: operation.title, detail: operation.detail, amount: operation.amount,
                kind: .past, isHidden: operation.isHidden
            )
        }
        for operation in expected {
            let wanted = operation.date.map { RecurrenceCalendar.days(from: first, to: $0) } ?? lastExpectedDay
            let day = min(lastExpectedDay, max(firstExpectedDay, wanted))
            let detail = operation.detail ?? (wanted < firstExpectedDay ? "Attendu le \(CurveDates.short(operation.date ?? now))" : "Prévu")
            items.append(Item(
                id: operation.id, transactionId: operation.transactionId, day: day,
                title: operation.title, detail: detail, amount: operation.amount, kind: operation.kind, date: operation.date
            ))
        }
        // Le solde après charges reste la référence : ce que la liste n'explique pas est montré, pas caché.
        let gap = afterCharges - balance - expected.reduce(0) { $0 + $1.amount }
        if abs(gap) >= 0.01 {
            items.append(Item(
                id: Self.gapId, day: firstExpectedDay, title: "Ajustement", detail: "Charges étalées sur l’année ou date inconnue",
                amount: (gap * 100).rounded() / 100, kind: .charge
            ))
        }
        if let salaryAmount {
            items.append(Item(id: "salaire", day: end, title: "Salaire", detail: "Prévu", amount: salaryAmount, kind: .salary))
        }

        var changes = [Double](repeating: 0, count: end + 1)
        for item in items { changes[item.day] += item.amount }
        var balances = [Double](repeating: balance, count: end + 1)
        for day in stride(from: today - 1, through: 0, by: -1) { balances[day] = balances[day + 1] - changes[day + 1] }
        for day in firstExpectedDay...end { balances[day] = balances[day - 1] + changes[day] }

        self.start = first
        self.today = today
        self.end = end
        self.balances = balances.map { ($0 * 100).rounded() / 100 }
        self.items = items.sorted { ($0.day, $0.amount) < ($1.day, $1.amount) }
        self.afterCharges = afterCharges
        isPast = false
    }

    /// Mois terminé, de `pastStart` à la veille de `end`.
    init(pastStart: Date, end: Date, closingBalance: Double, past: [Past]) {
        let first = Calendar.current.startOfDay(for: pastStart)
        let last = max(0, RecurrenceCalendar.days(from: first, to: end) - 1)
        let items = past.map { operation in
            Item(
                id: operation.id.uuidString, transactionId: operation.id,
                day: min(last, max(0, RecurrenceCalendar.days(from: first, to: operation.date))),
                title: operation.title, detail: operation.detail, amount: operation.amount,
                kind: .past, isHidden: operation.isHidden
            )
        }
        var changes = [Double](repeating: 0, count: last + 1)
        for item in items { changes[item.day] += item.amount }
        var balances = [Double](repeating: closingBalance, count: last + 1)
        for day in stride(from: last - 1, through: 0, by: -1) { balances[day] = balances[day + 1] - changes[day + 1] }

        start = first
        today = last
        self.end = last
        self.balances = balances.map { ($0 * 100).rounded() / 100 }
        self.items = items.sorted { ($0.day, $0.amount) < ($1.day, $1.amount) }
        afterCharges = closingBalance
        isPast = true
    }

    func date(_ day: Int) -> Date { Calendar.current.date(byAdding: .day, value: day, to: start) ?? start }

    func items(on day: Int) -> [Item] { items.filter { $0.day == day } }

    /// Jour le plus bas entre aujourd'hui et la veille du salaire.
    func lowestDay(in values: [Double]) -> Int {
        (today..<end).min { values[$0] < values[$1] } ?? today
    }

    /// Milieu des jours qui se suivent au plus bas.
    func lowestStretch(in values: [Double]) -> Int {
        let first = lowestDay(in: values)
        let last = (first..<max(first + 1, end)).prefix { values.indices.contains($0) && abs(values[$0] - values[first]) < 0.01 }.last ?? first
        return (first + last) / 2
    }

    /// Courbe si l'on dépensait `amount` ce jour-là.
    func balances(spending amount: Double, on day: Int) -> [Double] {
        balances.enumerated().map { $0.offset >= day ? $0.element - amount : $0.element }
    }
}

// MARK: - Dates en toutes lettres

enum CurveDates {
    private static let fr = Locale(identifier: "fr_FR")

    /// « 5 janvier »
    static func short(_ date: Date) -> String { firstOfMonth(date.formatted(.dateTime.day().month(.wide).locale(fr))) }
    /// « 5 janv. »
    static func dayShort(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).locale(fr)) }
    /// « mardi 5 janvier »
    static func long(_ date: Date) -> String { firstOfMonth(date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(fr))) }
    /// « janvier »
    static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).locale(fr)) }
    /// « janv. »
    static func monthShort(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).locale(fr)) }
    /// « janvier 2027 »
    static func monthYear(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).year().locale(fr)) }

    private static func firstOfMonth(_ text: String) -> String {
        text.replacingOccurrences(of: "\\b1 (?=\\p{L})", with: "1er ", options: .regularExpression)
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

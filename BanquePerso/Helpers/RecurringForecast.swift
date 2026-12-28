import Foundation
import SwiftData

// MARK: - Séries récurrentes

/// Charge ou remboursement récurrent, reconstitué à partir de l'historique (montant actuel, dernière et prochaine échéance).
struct RecurringSeries: Identifiable, Hashable, Sendable {
    /// Dernière opération marquée récurrente.
    let id: UUID
    let name: String
    let labelKey: String
    let icon: String
    let colorHex: String?
    let frequency: RecurrenceFrequency
    /// Part réellement payée (montant divisé si la charge est partagée).
    let amount: Double
    let isIncome: Bool
    /// Ancien tarif et date du premier prélèvement au nouveau tarif.
    let previousAmount: Double?
    let changeDate: Date?
    let lastDate: Date
    let nextDate: Date
    let endDate: Date?
    /// Jour du mois habituel (peut dépasser 31 : échéance à cheval sur le début de mois).
    let typicalDay: Int
    /// Au moins trois échéances espacées normalement.
    let isRegular: Bool
    /// Plus rien depuis longtemps : probablement résiliée.
    let isStopped: Bool
    /// Second prélèvement identique à quelques jours d'écart.
    let repeatedOn: Date?
    let memberIds: Set<UUID>
    /// Opérations marquées récurrentes à un tarif qui n'a plus cours : à ne plus attendre.
    let obsoleteIds: Set<UUID>
    /// Prélèvements au nouveau tarif, pas marqués récurrents.
    let newPriceIds: Set<UUID>

    var annualCost: Double { Transaction.monthlyEquivalent(of: amount, frequency: frequency) * 12 }

    var increase: Double? {
        guard let previousAmount, amount > previousAmount else { return nil }
        return amount - previousAmount
    }
}

/// Lecture de l'historique utile aux prévisions. Faite hors du thread principal, dans un contexte dédié.
struct RecurringOverview: Sendable {
    struct Operation: Sendable {
        var id = UUID()
        var amount: Double
        var date: Date
        var name: String
        var labelKey: String
        var matchLabel: String
        var isIncome = false
        /// Charge récurrente ou remboursement récurrent.
        var isRecurring = false
        var isPending = false
        var isSalary = false
        var isVariable = false
        var frequency: RecurrenceFrequency?
        var divisor = 1
        var endDate: Date?
        var icon = "repeat.circle.fill"
        var colorHex: String?
    }

    var series: [RecurringSeries] = []
    /// Montant du dernier salaire reçu sur ce profil (nil : le salaire arrive sur un autre compte).
    var salaryAmount: Double?

    var active: [RecurringSeries] { series.filter { !$0.isStopped } }
    var charges: [RecurringSeries] { series.filter { !$0.isIncome } }

    init(operations: [Operation], now: Date = Date()) {
        series = Self.buildSeries(operations, now: now)
        let recent = Calendar.current.date(byAdding: .day, value: -70, to: now) ?? now
        let salaries = operations.filter { $0.isSalary && $0.date >= recent }.sorted { $0.date > $1.date }
        if let last = salaries.first {
            // Prime ou complément versé à quelques jours d'écart : garder le versement principal.
            salaryAmount = salaries.filter { last.date.timeIntervalSince($0.date) < 10 * 86_400 }.map(\.amount).max()
        }
    }

    static func load(container: ModelContainer, profileId: UUID, now: Date = Date()) async -> RecurringOverview {
        await Task.detached(priority: .userInitiated) {
            RecurringOverview(operations: operations(in: ModelContext(container), profileId: profileId, now: now), now: now)
        }.value
    }

    private static func operations(in context: ModelContext, profileId: UUID, now: Date) -> [Operation] {
        let cal = Calendar.current
        let recentStart = cal.date(byAdding: .month, value: -14, to: now) ?? now
        let oldStart = cal.date(byAdding: .month, value: -26, to: now) ?? now
        var recent = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { $0.date >= recentStart && !$0.isHidden },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        recent.fetchLimit = 6_000
        // Charges annuelles : remonter plus loin, mais seulement pour les opérations récurrentes.
        var old = FetchDescriptor<Transaction>(
            predicate: #Predicate<Transaction> { $0.date >= oldStart && $0.date < recentStart && $0.isRecurrent && !$0.isHidden },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        old.fetchLimit = 1_000

        let all: [Transaction]
        do {
            all = try context.fetch(recent) + context.fetch(old)
        } catch {
            AppLogger.data.error("RecurringOverview: lecture impossible — \(error.localizedDescription)")
            return []
        }
        return all.compactMap { operation(from: $0, profileId: profileId) }
    }

    /// `nil` hors des comptes courants visibles, comme l'accueil.
    private static func operation(from tx: Transaction, profileId: UUID?) -> Operation? {
        if let account = tx.account, account.isHidden || account.isSavings { return nil }
        let isRecurring = tx.isRecurrent && (tx.type == .expense || tx.isRecurringRefund) && tx.recurrenceFrequency != nil
        return Operation(
            id: tx.id,
            amount: tx.amount,
            date: tx.date,
            name: tx.listDisplayTitle,
            labelKey: RecurringChargeMatching.recurringNormalizedLabel(for: tx),
            matchLabel: RecurringChargeMatching.matchingLabel(for: tx),
            isIncome: tx.type == .income,
            isRecurring: isRecurring,
            isPending: tx.isPendingBankBooking,
            isSalary: tx.type == .income && tx.incomeSource == .salary,
            isVariable: isRecurring && VariableRefundStore.isVariable(tx, profileId: profileId),
            frequency: tx.recurrenceFrequency,
            divisor: max(1, tx.recurrenceDivisor ?? 1),
            endDate: isRecurring ? RecurrenceEndStore.endDate(for: tx, profileId: profileId) : nil,
            icon: tx.category?.icon ?? (tx.type == .income ? "arrow.down.left.circle.fill" : "repeat.circle.fill"),
            colorHex: tx.category?.colorHex
        )
    }

    /// Même calcul que `load` pour des opérations déjà lues (accueil) : seules celles utiles à `recurring` sont converties.
    static func chargePrices(in transactions: [Transaction], recurring: [Transaction], profileId: UUID?, now: Date = Date()) -> RecurringPrices {
        guard !recurring.isEmpty else { return RecurringPrices() }
        let start = Calendar.current.date(byAdding: .month, value: -14, to: now) ?? now
        let labels = Set(recurring.map(RecurringChargeMatching.recurringNormalizedLabel))
        let amounts = Set(recurring.flatMap { [$0.amount, $0.amount / Double(max(1, $0.recurrenceDivisor ?? 1))] })
        let operations = transactions.compactMap { tx -> Operation? in
            guard tx.type == .expense, !tx.isHidden, tx.date >= start || tx.isRecurrent else { return nil }
            guard amounts.contains(where: { isSameAmount(tx.amount, $0) })
                    || labels.contains(RecurringChargeMatching.recurringNormalizedLabel(for: tx)) else { return nil }
            return operation(from: tx, profileId: profileId)
        }
        return RecurringPrices(series: buildSeries(operations, now: now))
    }

    // MARK: Regroupement

    /// Même tolérance que `RecurringChargeMatching` (±2 %).
    private static func isSameAmount(_ a: Double, _ b: Double) -> Bool {
        abs(a - b) <= max(abs(b) * 0.02, 0.01)
    }

    /// Opérations marquées récurrentes d'un même tarif, et toutes les échéances retrouvées à ce tarif.
    private struct Tariff {
        var anchor: Operation
        var members: [Operation]
        var occurrences: [Operation] = []
        var first: Date { occurrences.first?.date ?? anchor.date }
        var last: Date { occurrences.last?.date ?? anchor.date }
    }

    static func buildSeries(_ operations: [Operation], now: Date) -> [RecurringSeries] {
        let sorted = operations.sorted { $0.date < $1.date }
        let marked = sorted.filter { $0.isRecurring && $0.frequency != nil && !$0.labelKey.isEmpty }
        let groups = Dictionary(grouping: marked) { "\($0.isIncome)|\($0.labelKey)|\($0.frequency?.rawValue ?? "")" }

        return groups.values.flatMap { group -> [RecurringSeries] in
            var tariffs: [Tariff] = []
            for operation in group.reversed() {
                if let index = tariffs.firstIndex(where: { $0.anchor.isVariable || isSameAmount(operation.amount, $0.anchor.amount) }) {
                    tariffs[index].members.append(operation)
                } else {
                    tariffs.append(Tariff(anchor: operation, members: [operation]))
                }
            }
            for index in tariffs.indices {
                tariffs[index].occurrences = occurrences(of: tariffs[index].anchor, in: sorted)
            }
            // Un tarif apparu après la dernière échéance d'un autre le remplace, s'il est arrivé à la date de la suivante
            // ou si celle-ci n'est jamais venue. Deux crédits du même organisme se chevauchent : ils restent deux séries.
            let current = tariffs.filter { tariff in
                guard let frequency = tariff.anchor.frequency else { return true }
                let due = nextDue(after: tariff.last, dates: tariff.occurrences.map(\.date), frequency: frequency)
                let tolerance = RecurrenceCalendar.toleranceDays(frequency)
                return !tariffs.contains { other in
                    other.first > tariff.last
                        && (abs(RecurrenceCalendar.days(from: due, to: other.first)) <= tolerance
                            || RecurrenceCalendar.days(from: due, to: now) > tolerance)
                }
            }
            let currentIds = Set(current.map(\.anchor.id))
            let replacedIds = Set(tariffs.filter { !currentIds.contains($0.anchor.id) }.flatMap(\.members).map(\.id))
            return current.compactMap { tariff in
                let replaced = tariffs.filter { $0.last < tariff.first }.max { $0.last < $1.last }
                return makeSeries(
                    tariff,
                    replaced: current.count == 1 ? replaced : nil,
                    replacedIds: replacedIds,
                    canFollowNewPrice: current.count == 1,
                    operations: sorted,
                    now: now
                )
            }
        }
        .sorted { $0.annualCost > $1.annualCost }
    }

    private static func occurrences(of anchor: Operation, in sorted: [Operation]) -> [Operation] {
        let minimum = anchor.amount * RecurringChargeMatching.variableRefundMinimumShare
        return sorted.filter { operation in
            guard operation.isIncome == anchor.isIncome else { return false }
            let amountMatches = anchor.isVariable
                ? operation.amount >= minimum
                : isSameAmount(operation.amount, anchor.amount)
                    || (anchor.divisor > 1 && isSameAmount(operation.amount, anchor.amount / Double(anchor.divisor)))
            return amountMatches && RecurringChargeMatching.labelsMatch(anchor.matchLabel, operation.matchLabel)
        }
    }

    private static func makeSeries(
        _ tariff: Tariff,
        replaced: Tariff?,
        replacedIds: Set<UUID>,
        canFollowNewPrice: Bool,
        operations: [Operation],
        now: Date
    ) -> RecurringSeries? {
        let anchor = tariff.anchor
        guard let frequency = anchor.frequency else { return nil }
        if let end = anchor.endDate, end < Calendar.current.startOfDay(for: now) { return nil }

        var dates = tariff.occurrences.map(\.date)
        if dates.isEmpty { dates = [anchor.date] }
        var amount = anchor.isVariable
            ? tariff.occurrences.suffix(3).map(\.amount).reduce(0, +) / Double(max(1, tariff.occurrences.suffix(3).count))
            : anchor.amount
        var previousAmount: Double?
        var changeDate: Date?

        // Un seul prélèvement à l'ancien montant ne prouve pas un tarif stable (facture d'énergie qui varie chaque mois).
        let provenCount = frequency == .yearly ? 1 : 2
        if let replaced, replaced.occurrences.count >= provenCount {
            previousAmount = replaced.anchor.amount
            changeDate = tariff.first
            dates = replaced.occurrences.map(\.date) + dates
        }
        let newPrices = canFollowNewPrice && !anchor.isVariable
            ? unmarkedNewPrices(after: tariff, frequency: frequency, operations: operations)
            : []
        if let latest = newPrices.last {
            amount = latest.amount
            dates += newPrices.map(\.date)
            // Hausse à signaler : tarif en cours comparé à celui, stable, qui le précédait.
            let history = tariff.occurrences + newPrices
            let start = (history.lastIndex { !isSameAmount($0.amount, latest.amount) } ?? -1) + 1
            let before = start > 0 ? history[start - 1].amount : latest.amount
            let isProven = history[..<start].reversed().prefix(while: { isSameAmount($0.amount, before) }).count >= provenCount
            previousAmount = isProven ? before : nil
            changeDate = isProven ? history[start].date : nil
        }

        let last = dates.max() ?? anchor.date
        let typicalDay = Self.typicalDay(dates)
        let next = nextDue(after: last, dates: dates, frequency: frequency)
        let daysLate = RecurrenceCalendar.days(from: next, to: now)

        return RecurringSeries(
            id: anchor.id,
            name: anchor.name,
            labelKey: anchor.labelKey,
            icon: anchor.icon,
            colorHex: anchor.colorHex,
            frequency: frequency,
            amount: amount / Double(anchor.divisor),
            isIncome: anchor.isIncome,
            previousAmount: previousAmount.map { $0 / Double(anchor.divisor) },
            changeDate: changeDate,
            lastDate: last,
            nextDate: next,
            endDate: anchor.endDate,
            typicalDay: typicalDay,
            isRegular: isRegular(dates, frequency: frequency),
            isStopped: daysLate > RecurrenceCalendar.stoppedAfterDays(frequency),
            repeatedOn: repeatedDebit(tariff, frequency: frequency),
            memberIds: Set(tariff.members.map(\.id)),
            // Deux marques à quelques centimes près (±2 %) : une seule charge, au montant le plus récent.
            obsoleteIds: replacedIds.union(tariff.members.filter { $0.amount != anchor.amount && !anchor.isVariable }.map(\.id)),
            newPriceIds: Set(newPrices.map(\.id))
        )
    }

    /// Prélèvements à un nouveau tarif, pas marqués récurrents : même libellé exact, chacun à la date attendue, montant proche
    /// du précédent. Vide si un autre achat chez ce marchand rend le rapprochement douteux.
    private static func unmarkedNewPrices(after tariff: Tariff, frequency: RecurrenceFrequency, operations: [Operation]) -> [Operation] {
        let anchor = tariff.anchor
        let window = tariff.occurrences.suffix(3).first?.date ?? tariff.last
        let others = operations.filter {
            $0.isIncome == anchor.isIncome && $0.labelKey == anchor.labelKey && $0.date >= window
                && !isSameAmount($0.amount, anchor.amount)
        }
        var dates = tariff.occurrences.isEmpty ? [anchor.date] : tariff.occurrences.map(\.date)
        var last = tariff.last
        var amount = anchor.amount
        for (index, operation) in others.enumerated() {
            // Même prélèvement en attente puis comptabilisé.
            if index > 0, isSameAmount(operation.amount, amount), RecurrenceCalendar.days(from: last, to: operation.date) <= 4 { continue }
            let due = nextDue(after: last, dates: dates, frequency: frequency)
            guard operation.date > last,
                  operation.amount >= amount * 0.5, operation.amount <= amount * 1.6,
                  abs(RecurrenceCalendar.days(from: due, to: operation.date)) <= RecurrenceCalendar.toleranceDays(frequency)
            else { return [] }
            last = operation.date
            amount = operation.amount
            dates.append(last)
        }
        return others
    }

    private static func nextDue(after last: Date, dates: [Date], frequency: RecurrenceFrequency) -> Date {
        RecurrenceCalendar.next(after: last, frequency: frequency, typicalDay: typicalDay(dates))
    }

    private static func repeatedDebit(_ tariff: Tariff, frequency: RecurrenceFrequency) -> Date? {
        guard frequency != .weekly, !tariff.anchor.isIncome, !tariff.anchor.isVariable else { return nil }
        let booked = tariff.occurrences.filter { !$0.isPending && $0.labelKey == tariff.anchor.labelKey }.suffix(2)
        guard booked.count == 2, let first = booked.first, let second = booked.last,
              RecurrenceCalendar.days(from: first.date, to: second.date) <= 10 else { return nil }
        return second.date
    }

    /// Dates distinctes : une opération en attente puis comptabilisée ne compte qu'une fois.
    private static func distinctDates(_ dates: [Date]) -> [Date] {
        dates.sorted().reduce(into: []) { kept, date in
            if let last = kept.last, RecurrenceCalendar.days(from: last, to: date) <= 4 { return }
            kept.append(date)
        }
    }

    private static func isRegular(_ dates: [Date], frequency: RecurrenceFrequency) -> Bool {
        let recent = Array(distinctDates(dates).suffix(4))
        guard recent.count >= 3 else { return false }
        return zip(recent, recent.dropFirst()).allSatisfy { previous, date in
            let expected = RecurrenceCalendar.advance(previous, by: 1, frequency: frequency)
            return abs(RecurrenceCalendar.days(from: expected, to: date)) <= RecurrenceCalendar.toleranceDays(frequency)
        }
    }

    private static func typicalDay(_ dates: [Date]) -> Int {
        var days = dates.sorted().suffix(6).map { Calendar.current.component(.day, from: $0) }
        guard let low = days.min(), let high = days.max() else { return 1 }
        // « Le 1er » tombe parfois le 30 ou le 31 : les ramener du même côté avant de prendre la valeur médiane.
        if high - low > 15 { days = days.map { $0 < 15 ? $0 + 30 : $0 } }
        return days.sorted()[days.count / 2]
    }
}

// MARK: - Changements de prix

/// Ce que l'accueil et l'écran Charges doivent savoir des charges dont le prix a changé :
/// anciens montants à ne plus attendre, et prélèvements au nouveau prix qui les règlent.
struct RecurringPrices: Sendable {
    private(set) var obsoleteIds: Set<UUID> = []
    private var changedByMember: [UUID: RecurringSeries] = [:]

    init(series: [RecurringSeries] = []) {
        for item in series where !item.isIncome {
            obsoleteIds.formUnion(item.obsoleteIds)
            guard !item.newPriceIds.isEmpty else { continue }
            for id in item.memberIds { changedByMember[id] = item }
        }
    }

    var newPriceIds: Set<UUID> { changedByMember.values.reduce(into: []) { $0.formUnion($1.newPriceIds) } }

    /// Série dont le prix en cours diffère du montant marqué (nil : montant marqué toujours valable).
    func changedSeries(for transaction: Transaction) -> RecurringSeries? { changedByMember[transaction.id] }

    func monthlyAmount(of transaction: Transaction) -> Double {
        changedSeries(for: transaction).map { $0.annualCost / 12 } ?? transaction.monthlyEquivalentAmount
    }

    /// Charges réglées par un prélèvement au nouveau prix (représentants, comme `paidRepresentativeIds`).
    func paidIds(among representatives: [Transaction], candidates: [Transaction]) -> Set<UUID> {
        let candidateIds = Set(candidates.map(\.id))
        return Set(representatives.filter { !(changedSeries(for: $0)?.newPriceIds.isDisjoint(with: candidateIds) ?? true) }.map(\.id))
    }
}

/// Calculs de dates communs aux échéances.
enum RecurrenceCalendar {
    private static var cal: Calendar { .current }

    static func days(from start: Date, to end: Date) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0
    }

    static func advance(_ date: Date, by count: Int, frequency: RecurrenceFrequency) -> Date {
        let result: Date?
        switch frequency {
        case .weekly: result = cal.date(byAdding: .day, value: 7 * count, to: date)
        case .monthly: result = cal.date(byAdding: .month, value: count, to: date)
        case .quarterly: result = cal.date(byAdding: .month, value: 3 * count, to: date)
        case .yearly: result = cal.date(byAdding: .year, value: count, to: date)
        }
        return cal.startOfDay(for: result ?? date)
    }

    /// Échéance suivante, recalée sur le jour habituel (un week-end décale souvent un prélèvement de un à trois jours).
    static func next(after last: Date, frequency: RecurrenceFrequency, typicalDay: Int) -> Date {
        let base = advance(last, by: 1, frequency: frequency)
        guard frequency != .weekly else { return base }
        let candidates = (-1...1).compactMap { offset -> Date? in
            guard let month = cal.date(byAdding: .month, value: offset, to: base),
                  let first = cal.date(from: cal.dateComponents([.year, .month], from: month)) else { return nil }
            return cal.date(byAdding: .day, value: typicalDay - 1, to: first)
        }
        let nearest = candidates.min { abs(days(from: base, to: $0)) < abs(days(from: base, to: $1)) }
        guard let nearest, abs(days(from: base, to: nearest)) <= toleranceDays(frequency) else { return base }
        return nearest
    }

    static func toleranceDays(_ frequency: RecurrenceFrequency) -> Int {
        switch frequency {
        case .weekly: return 2
        case .monthly: return 7
        case .quarterly: return 12
        case .yearly: return 20
        }
    }

    /// Retard au-delà duquel une échéance est signalée comme manquante.
    static func lateAfterDays(_ frequency: RecurrenceFrequency) -> Int {
        switch frequency {
        case .weekly: return 3
        case .monthly, .quarterly: return 5
        case .yearly: return 15
        }
    }

    /// Retard au-delà duquel la série est considérée comme arrêtée.
    static func stoppedAfterDays(_ frequency: RecurrenceFrequency) -> Int {
        switch frequency {
        case .weekly: return 14
        case .monthly, .quarterly: return 45
        case .yearly: return 60
        }
    }
}

// MARK: - Coches manuelles

/// Charges cochées ou décochées à la main dans l'écran Charges, pour la période commençant à `periodStart`.
struct ManualChargeMarks: Sendable, Equatable {
    var paid: Set<UUID> = []
    var unpaid: Set<UUID> = []

    private static func key(_ base: String, profileId: UUID?, periodStart: Date) -> String {
        ProfileStore.defaultsKey("\(base)_\(Int(periodStart.timeIntervalSince1970))", optionalProfileId: profileId)
    }

    static func load(profileId: UUID?, periodStart: Date) -> ManualChargeMarks {
        func ids(_ base: String) -> Set<UUID> {
            let raw = UserDefaults.standard.stringArray(forKey: key(base, profileId: profileId, periodStart: periodStart)) ?? []
            return Set(raw.compactMap(UUID.init(uuidString:)))
        }
        return ManualChargeMarks(paid: ids("manualPaidCharges"), unpaid: ids("manualUnpaidCharges"))
    }

    func save(profileId: UUID?, periodStart: Date) {
        UserDefaults.standard.set(paid.map(\.uuidString), forKey: Self.key("manualPaidCharges", profileId: profileId, periodStart: periodStart))
        UserDefaults.standard.set(unpaid.map(\.uuidString), forKey: Self.key("manualUnpaidCharges", profileId: profileId, periodStart: periodStart))
    }

    /// Coche ou décoche. « Pas passée » n'est retenu que contre un débit trouvé par l'app : sinon, une coche
    /// annulée empêcherait de reconnaître le vrai prélèvement quand il arrive.
    mutating func toggle(_ id: UUID, isPaid: Bool, isBooked: Bool) {
        if isPaid {
            paid.remove(id)
            if isBooked { unpaid.insert(id) }
        } else {
            unpaid.remove(id)
            if !isBooked { paid.insert(id) }
        }
    }
}

// MARK: - Prévision de solde

/// Solde prévu jour par jour : solde actuel, puis chaque charge, remboursement et salaire à sa date.
/// Les achats du quotidien n'y figurent pas.
struct RecurringForecast: Sendable {
    struct Event: Identifiable, Hashable, Sendable {
        enum Kind: Sendable { case charge, refund, salary }
        let id: String
        let date: Date
        let name: String
        /// Négatif pour une charge.
        let amount: Double
        let kind: Kind
        /// Attendu à une date déjà passée : replacé aujourd'hui.
        let isLate: Bool
        let icon: String
        let colorHex: String?
    }

    struct Day: Identifiable, Sendable {
        let date: Date
        let events: [Event]
        let balance: Double
        var id: Date { date }
    }

    let startingBalance: Double
    let days: [Day]
    let nextSalary: Date

    /// Jour le plus bas avant le prochain salaire (nil si aucune échéance d'ici là).
    var lowestBeforeSalary: Day? {
        days.filter { $0.date < nextSalary }.min { $0.balance < $1.balance }
    }

    func balance(on date: Date) -> Double {
        days.last { $0.date <= date }?.balance ?? startingBalance
    }

    init(
        overview: RecurringOverview,
        startingBalance: Double,
        nextSalary: Date,
        periodStart: Date,
        horizon: Date,
        marks: ManualChargeMarks = ManualChargeMarks(),
        now: Date = Date()
    ) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let salaryDay = cal.startOfDay(for: nextSalary)
        var events: [Event] = []

        for series in overview.active {
            func append(_ date: Date, isLate: Bool) {
                events.append(Event(
                    id: "\(series.id)-\(date.timeIntervalSince1970)-\(isLate)",
                    date: isLate ? today : date,
                    name: series.name,
                    amount: series.isIncome ? series.amount : -series.amount,
                    kind: series.isIncome ? .refund : .charge,
                    isLate: isLate,
                    icon: series.icon,
                    colorHex: series.colorHex
                ))
            }
            var date = series.nextDate
            if !marks.unpaid.isDisjoint(with: series.memberIds), series.lastDate >= periodStart {
                // Décochée à la main : l'utilisateur dit qu'elle n'est pas encore passée.
                append(today, isLate: true)
            } else if !marks.paid.isDisjoint(with: series.memberIds), date < max(salaryDay, today) {
                date = RecurrenceCalendar.next(after: date, frequency: series.frequency, typicalDay: series.typicalDay)
            } else if date < today {
                append(date, isLate: true)
            }
            while date < today {
                date = RecurrenceCalendar.next(after: date, frequency: series.frequency, typicalDay: series.typicalDay)
            }
            while date <= horizon, series.endDate.map({ date <= $0 }) ?? true {
                append(date, isLate: false)
                date = RecurrenceCalendar.next(after: date, frequency: series.frequency, typicalDay: series.typicalDay)
            }
        }

        if let amount = overview.salaryAmount {
            var date = salaryDay
            var isFirst = true
            while max(date, today) <= horizon {
                let isLate = isFirst && date < today
                events.append(Event(
                    id: "salary-\(date.timeIntervalSince1970)",
                    date: max(date, today),
                    name: "Salaire",
                    amount: amount,
                    kind: .salary,
                    isLate: isLate,
                    icon: "banknote.fill",
                    colorHex: nil
                ))
                date = RecurrenceCalendar.advance(date, by: 1, frequency: .monthly)
                isFirst = false
            }
        }

        var balance = startingBalance
        self.days = Dictionary(grouping: events, by: \.date).sorted { $0.key < $1.key }.map { date, events in
            balance += events.reduce(0) { $0 + $1.amount }
            return Day(date: date, events: events.sorted { $0.amount > $1.amount }, balance: (balance * 100).rounded() / 100)
        }
        self.startingBalance = startingBalance
        self.nextSalary = salaryDay
    }
}

// MARK: - Budget par jour

/// « Tu peux dépenser X € par jour jusqu'à ton salaire » : solde après charges réparti sur les jours restants.
struct DailyBudget: Equatable {
    let available: Double
    let daysLeft: Int
    let nextSalary: Date
    let isSalaryLate: Bool

    var perDay: Double { max(0, available) / Double(daysLeft) }

    init(available: Double, nextSalary: Date, now: Date = Date()) {
        let days = RecurrenceCalendar.days(from: now, to: nextSalary)
        self.available = available
        self.nextSalary = nextSalary
        // Aujourd'hui compte ; salaire attendu aujourd'hui ou en retard : tout est disponible.
        daysLeft = max(1, days)
        isSalaryLate = days <= 0
    }
}

#if DEBUG
import Foundation
import SwiftData

/// Fausses données pour le simulateur (DEBUG uniquement).
/// Activé par l'argument de lancement `-demoData` ; n'écrit que dans un store sans aucun compte.
@MainActor
enum DemoDataSeeder {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-demoData")
    }

    static func seedIfNeeded(container: ModelContainer) {
        guard isEnabled else { return }
        let context = container.mainContext
        let existingAccounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
        guard existingAccounts.isEmpty else { return }

        let categories = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        func cat(_ name: String) -> Category? { categories.first { $0.name == name } }

        let courant = Account(name: "Compte courant", balance: 1842.37, sortOrder: 0)
        let livretA = Account(name: "Livret A", balance: 8450, isSavings: true, sortOrder: 1,
                              iconName: Account.iconFor(name: "Livret A", isSavings: true), showInEpargneSection: true)
        let ldds = Account(name: "LDDS", balance: 3200, isSavings: true, sortOrder: 2,
                           iconName: Account.iconFor(name: "LDDS", isSavings: true), showInEpargneSection: true)
        [courant, livretA, ldds].forEach { context.insert($0) }

        let cal = Calendar.current
        let now = Date()
        // Mois fictif dont aujourd'hui est toujours le 14 : des charges passées et d'autres à venir, quelle que soit la date.
        let today = 14
        func day(_ monthsAgo: Int, _ dayOfMonth: Int) -> Date {
            let sameDay = cal.date(byAdding: .month, value: -monthsAgo, to: cal.startOfDay(for: now)) ?? now
            let hours = monthsAgo == 0 && dayOfMonth == today ? 0 : 12
            return cal.date(byAdding: .hour, value: (dayOfMonth - today) * 24 + hours, to: sameDay) ?? sameDay
        }

        func add(_ amount: Double, _ date: Date, _ merchant: String, _ type: TransactionType,
                 category: String? = nil, source: IncomeSource? = nil, recurrent: Bool = false) {
            guard date <= now else { return }
            context.insert(Transaction(
                amount: amount, date: date, type: type, incomeSource: source, merchant: merchant,
                isRecurrent: recurrent, recurrenceFrequency: recurrent ? .monthly : nil,
                account: courant, category: category.flatMap(cat)
            ))
        }

        for m in 0...3 {
            add(2650, day(m, 28), "VIR SALAIRE ACME SAS", .income, source: .salary)
            add(850, day(m, 5), "Loyer appartement", .expense, category: "Logement", recurrent: true)
            add(39.99, day(m, 8), "Free Mobile", .expense, category: "Logement", recurrent: true)
            add(13.49, day(m, 12), "Netflix", .expense, category: "Loisirs", recurrent: true)
            add(11.99, day(m, 15), "Spotify", .expense, category: "Loisirs", recurrent: true)
            add(86.40, day(m, 20), "Navigo", .expense, category: "Transport", recurrent: true)
            add(45, day(m, 25), "Mutuelle Alan", .expense, category: "Santé", recurrent: true)
            // Remboursement récurrent : la participation employeur Navigo.
            add(43.20, day(m, 26), "Participation transport employeur", .income, source: .refund, recurrent: true)
            add(18.50, day(m, 18), "Remboursement CPAM", .income, source: .refund)

            let groceries: [(Int, Double, String)] = [(2, 64.12, "Carrefour"), (9, 42.80, "Monoprix"),
                                                     (16, 71.35, "Carrefour"), (23, 38.90, "Picard")]
            for (d, a, name) in groceries { add(a, day(m, d), name, .expense, category: "Alimentation") }
            add(27.50, day(m, 6), "Big Mamma", .expense, category: "Restaurants")
            add(14.20, day(m, 14), "Deliveroo", .expense, category: "Restaurants")
            add(32, day(m, 21), "Le Petit Bistrot", .expense, category: "Restaurants")
            add(19.99, day(m, 11), "Fnac", .expense, category: "Loisirs")
            add(45.60, day(m, 17), "TotalEnergies", .expense, category: "Transport")
        }
        // Quelques mouvements récents pour l'accueil.
        add(8.40, day(0, max(1, today - 1)), "Boulangerie Paul", .expense, category: "Alimentation")
        add(23.90, day(0, today), "Uber", .expense, category: "Transport")
        // Opérations en attente à la banque.
        for (amount, name) in [(12.60, "Carrefour"), (54.90, "Decathlon")] {
            let pending = Transaction(amount: amount, date: now, type: .expense, merchant: name, account: courant)
            pending.bankTransactionStatus = "PDNG"
            context.insert(pending)
        }

        // Bourse et historique inventés.
        func position(_ name: String, _ quantity: Double, price: Double, bought: Double) -> FinaryPosition {
            FinaryPosition(
                id: name, securityName: name, symbol: nil, isin: nil, securityType: nil, quantity: quantity,
                currentPrice: price, buyingPrice: bought, valuation: quantity * price,
                unrealizedPnl: quantity * (price - bought), unrealizedPnlRate: price / bought - 1
            )
        }
        let placements: [(id: String, name: String, type: String, lines: [FinaryPosition])] = [
            ("demo-pea", "PEA", "pea", [
                position("ETF Monde", 12, price: 310, bought: 260),
                position("ETF Europe", 20, price: 64, bought: 58),
                position("Action exemple", 5, price: 42, bought: 55)
            ]),
            ("demo-pee", "Épargne salariale", "pee", [position("Fonds actions", 90.5, price: 24, bought: 21)])
        ]
        var market = 0.0
        MarketBook.update(profileId: ProfileStore.shared.activeProfile.id) { book in
            for placement in placements {
                let value = placement.lines.reduce(0) { $0 + $1.valuation }
                let gain = placement.lines.reduce(0) { $0 + $1.unrealizedPnl }
                let account = FinaryAccount(id: placement.id, name: placement.name, balance: value, accountType: placement.type)
                account.upnl = gain
                account.buyingValue = value - gain
                context.insert(account)
                book.receive(balance: value, accountId: placement.id)
                book.receive(positions: placement.lines, gain: gain, buyingValue: value - gain, accountId: placement.id)
                market += value
            }
        }
        for daysAgo in 1...120 {
            guard let date = cal.date(byAdding: .day, value: -daysAgo, to: now) else { continue }
            let progress = 1 - Double(daysAgo) / 400 + 0.02 * sin(Double(daysAgo) / 6)
            context.insert(PortfolioSnapshot(date: date, finaryTotal: market * progress))
            context.insert(EpargneSnapshot(date: date, total: market * progress + 11_650 - Double(daysAgo / 30) * 250))
        }

        _ = context.safeSave(origin: "DemoDataSeeder")
        AppLogger.data.info("Données de démo insérées")
    }
}
#endif

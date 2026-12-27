import Foundation

/// Banque simulée de « Banque Préprod » : répond à la place d'Enable Banking pour un profil de test.
///
/// Seules les réponses HTTP sont fausses ; l'import, le solde, les charges et la pastille passent par le vrai code.
/// N'existe jamais dans l'app principale (`isAvailable`).
struct SimulatedBank: Codable, Equatable {

    struct Operation: Codable, Equatable {
        var reference: String
        var label: String
        var cents: Int            // négatif = débit
        var day: String           // yyyy-MM-dd
        var isPending = false
    }

    struct Charge: Codable, Equatable {
        let label: String
        let cents: Int
    }

    enum Failure: String, Codable {
        case allAccounts, secondAccount
    }

    static let charges: [Charge] = [
        Charge(label: "PRLV LOYER RESIDENCE", cents: 850_00),
        Charge(label: "PRLV ENERGIE VERTE", cents: 74_90),
        Charge(label: "PRLV FIBRE MAISON", cents: 29_99),
        Charge(label: "PRLV ASSURANCE HABITATION", cents: 45_50),
        Charge(label: "PRLV SALLE DE SPORT", cents: 34_90),
    ]
    private static let shops = ["CARREFOUR CITY", "DECATHLON", "MONOPRIX", "BOULANGERIE MARTIN", "FNAC", "PHARMACIE CENTRALE"]
    private static let bulkShops = ["CAFE DU PORT", "TABAC PRESSE", "PARKING INDIGO", "SUPERETTE", "FLEURISTE", "LAVERIE", "CINEMA"]

    /// Solde comptabilisé (hors opérations en attente).
    var mainBalanceCents = 2_400_00
    var secondBalanceCents = 320_00
    var operations: [Operation] = []
    /// Nombre de charges déjà débitées sur la période, dans l'ordre de `charges`.
    var debitedCharges = 0
    var failure: Failure?
    private var counter = 0

    // MARK: - Valeurs attendues dans l'app

    var expectedBalance: Double { Double(mainBalanceCents + secondBalanceCents) / 100 }

    /// Solde − opérations en attente − charges pas encore débitées.
    var expectedBalanceAfterCharges: Double {
        let pending = operations.filter(\.isPending).reduce(0) { $0 + $1.cents }
        let unpaid = Self.charges.dropFirst(debitedCharges).reduce(0) { $0 + $1.cents }
        return Double(mainBalanceCents + secondBalanceCents + pending - unpaid) / 100
    }

    var hasUnpaidCharge: Bool { debitedCharges < Self.charges.count }
    var hasPendingPurchase: Bool { operations.contains(where: \.isPending) }

    // MARK: - Événements bancaires

    /// Banque neuve : 6 mois de salaires et de charges, dernier salaire il y a 5 jours, aucune charge débitée depuis.
    static func seeded(now: Date = Date()) -> SimulatedBank {
        var bank = SimulatedBank()
        let cal = Calendar.current
        let lastSalary = cal.date(byAdding: .day, value: -5, to: now) ?? now
        for month in 0..<6 {
            guard let salary = cal.date(byAdding: .month, value: -month, to: lastSalary) else { continue }
            bank.add("VIR SALAIRE ENTREPRISE TEST", cents: 2_600_00, on: salary)
            guard month > 0, let debit = cal.date(byAdding: .day, value: 3, to: salary) else { continue }
            for charge in charges { bank.add(charge.label, cents: -charge.cents, on: debit) }
        }
        return bank
    }

    mutating func debitNextCharge(now: Date = Date()) {
        guard hasUnpaidCharge else { return }
        let charge = Self.charges[debitedCharges]
        add(charge.label, cents: -charge.cents, on: now)
        mainBalanceCents -= charge.cents
        debitedCharges += 1
    }

    /// Même charge, 8 % plus chère que d'habitude.
    mutating func debitNextChargeAtNewPrice(now: Date = Date()) {
        guard hasUnpaidCharge else { return }
        let charge = Self.charges[debitedCharges]
        let cents = charge.cents * 108 / 100
        add(charge.label, cents: -cents, on: now)
        mainBalanceCents -= cents
        debitedCharges += 1
    }

    mutating func addPendingPurchase(now: Date = Date()) {
        let shop = Self.shops[counter % Self.shops.count]
        add("CARTE \(shop) PARIS", cents: -(21_00 + (counter % 40) * 1_37), on: now, isPending: true)
    }

    /// Comme une vraie banque : l'opération en attente disparaît et revient sous une autre référence et un autre libellé.
    mutating func bookPendingPurchase() {
        guard let index = operations.firstIndex(where: \.isPending) else { return }
        let pending = operations.remove(at: index)
        let shop = pending.label.replacingOccurrences(of: "CARTE ", with: "").replacingOccurrences(of: " PARIS", with: "")
        counter += 1
        operations.append(Operation(reference: "sim-\(counter)", label: "\(shop) CB*1234", cents: pending.cents, day: pending.day))
        mainBalanceCents += pending.cents
    }

    /// Beaucoup d'opérations d'un coup, déjà comprises dans le solde.
    mutating func addBulkHistory(count: Int, now: Date = Date()) {
        for i in 0..<count {
            let day = Calendar.current.date(byAdding: .day, value: -(i % 13), to: now) ?? now
            add(Self.bulkShops[i % Self.bulkShops.count], cents: -(1_01 + counter * 7), on: day)
        }
    }

    private mutating func add(_ label: String, cents: Int, on date: Date, isPending: Bool = false) {
        counter += 1
        operations.append(Operation(reference: "sim-\(counter)", label: label, cents: cents, day: Self.dayString(date), isPending: isPending))
    }

    private static func dayString(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        return fmt.string(from: date)
    }
}

// MARK: - Persistance et branchement

extension SimulatedBank {

    #if DEBUG
    static var isEnabledForTests = false
    static var isAvailable: Bool { EnableBankingService.isPreprod || isEnabledForTests }
    #else
    static var isAvailable: Bool { EnableBankingService.isPreprod }
    #endif

    private static let accountPrefix = "simbank-"
    private static let sessionPrefix = "simulated-"
    private static let latencyNanoseconds: UInt64 = 300_000_000

    static func isSimulatedSession(_ sessionId: String) -> Bool {
        isAvailable && sessionId.hasPrefix(sessionPrefix)
    }

    static func load(profileId: UUID) -> SimulatedBank? {
        guard isAvailable,
              let data = UserDefaults.standard.data(forKey: ProfileStore.defaultsKey("simulatedBank", profileId: profileId))
        else { return nil }
        return try? JSONDecoder().decode(SimulatedBank.self, from: data)
    }

    func save(profileId: UUID) {
        guard Self.isAvailable, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: ProfileStore.defaultsKey("simulatedBank", profileId: profileId))
    }

    /// Enregistre la banque et sa « connexion » pour ce profil. `false` si le Keychain refuse.
    func connect(profileId: UUID) -> Bool {
        guard Self.isAvailable else { return false }
        let pid = profileId.uuidString
        // Pas de « _ » dans l'identifiant : l'import s'en sert de séparateur.
        let accounts = [
            EBAccount(uid: "\(Self.accountPrefix)main-\(pid)", iban: nil, name: "Compte courant simulé", currency: "EUR", cashAccountType: "CACC"),
            EBAccount(uid: "\(Self.accountPrefix)second-\(pid)", iban: nil, name: "Compte joint simulé", currency: "EUR", cashAccountType: "CACC"),
        ]
        guard let json = try? JSONEncoder().encode(accounts) else { return false }
        save(profileId: profileId)
        EnableBankingService.saveSessionValidUntil(Date().addingTimeInterval(90 * 86_400), profileId: pid)
        return KeychainHelper.saveEBAccounts(json, profileId: pid)
            && KeychainHelper.saveEBSessionId("\(Self.sessionPrefix)\(pid)", profileId: pid)
    }

    /// L'URL vise-t-elle un compte simulé ? Ces requêtes ne partent jamais sur le réseau.
    static func handles(_ url: URL) -> Bool {
        isAvailable && url.path.contains("/accounts/\(accountPrefix)")
    }

    static func response(to request: URLRequest) async throws -> (Data, URLResponse)? {
        guard let url = request.url, handles(url) else { return nil }
        try await Task.sleep(nanoseconds: latencyNanoseconds)
        let reply = answer(url)
        guard let http = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return (try JSONSerialization.data(withJSONObject: reply.json), http)
    }

    private static func answer(_ url: URL) -> (status: Int, json: [String: Any]) {
        // /accounts/simbank-main-<uuid>/balances
        let parts = url.pathComponents
        guard let uid = parts.first(where: { $0.hasPrefix(accountPrefix) }),
              let profileId = UUID(uuidString: String(uid.suffix(36))),
              let bank = load(profileId: profileId) else { return (404, [:]) }
        let isMain = uid.hasPrefix("\(accountPrefix)main-")

        if bank.failure == .allAccounts || (bank.failure == .secondAccount && !isMain) { return (503, [:]) }

        switch parts.last {
        case "balances":
            let cents = isMain ? bank.mainBalanceCents : bank.secondBalanceCents
            return (200, ["balances": [["balance_amount": amountJSON(cents), "balance_type": "CLBD"] as [String: Any]]])
        case "transactions":
            let from = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "date_from" }?.value ?? ""
            let operations = isMain ? bank.operations.filter { $0.day >= from } : []
            return (200, ["transactions": operations.map(\.json)])
        default:
            return (404, [:])
        }
    }

    fileprivate static func amountJSON(_ cents: Int) -> [String: Any] {
        ["amount": String(format: "%.2f", Double(cents) / 100), "currency": "EUR"]
    }
}

private extension SimulatedBank.Operation {
    var json: [String: Any] {
        [
            "entry_reference": reference,
            "transaction_amount": SimulatedBank.amountJSON(abs(cents)),
            "credit_debit_indicator": cents < 0 ? "DBIT" : "CRDT",
            "status": isPending ? "PDNG" : "BOOK",
            "booking_date": day,
            "value_date": day,
            "remittance_information": [label],
        ]
    }
}

import Foundation

// MARK: - Module « Projet immo & épargne » — types de base et moteurs de calcul
//
// Tout ce fichier est pur (pas de SwiftData, pas d'UI) : les moteurs prennent des
// copies valeur en entrée et renvoient des résultats immuables. Testé par
// `BanquePersoTests/ProjetCalculsTests.swift`.

// MARK: - Énumérations

enum ProjetScenario: String, Codable, CaseIterable, Identifiable {
    case sansEnfant
    case avecEnfant

    var id: String { rawValue }

    var libelle: String {
        switch self {
        case .sansEnfant: return "Sans enfant"
        case .avecEnfant: return "Avec enfant"
        }
    }
}

/// Bloc du budget : le compte commun ou l'une des deux personnes.
/// Les noms affichés viennent de `ProjetParametres.nomPersonne1/2`.
enum ProjetBloc: String, Codable, CaseIterable, Identifiable {
    case commun
    case personne1
    case personne2

    var id: String { rawValue }

    var estPersonne: Bool { self != .commun }

    /// Anciennes données (module d'origine) : le bloc d'une personne portait son prénom.
    /// - Parameter blocs: valeurs enregistrées, dans l'ordre d'affichage des lignes.
    /// - Returns: le nouveau bloc de chaque valeur inconnue ; vide s'il n'y a rien à convertir.
    static func correspondance(blocs: [String], parametres: ProjetParametres) -> [String: ProjetBloc] {
        var inconnus: [String] = []
        for bloc in blocs where ProjetBloc(rawValue: bloc) == nil && !inconnus.contains(bloc) { inconnus.append(bloc) }
        var resultat: [String: ProjetBloc] = [:]
        // Par le prénom d'abord ; s'il a été changé depuis, par ordre d'affichage.
        for (nom, bloc) in [(parametres.nomPersonne1, ProjetBloc.personne1), (parametres.nomPersonne2, .personne2)] {
            if let ancien = inconnus.first(where: { ProjetTexte.normaliser($0) == ProjetTexte.normaliser(nom) }) {
                resultat[ancien] = bloc
            }
        }
        for ancien in inconnus where resultat[ancien] == nil {
            resultat[ancien] = [ProjetBloc.personne1, .personne2].first { !resultat.values.contains($0) } ?? .commun
        }
        return resultat
    }
}

enum ProjetSens: String, Codable, CaseIterable, Identifiable {
    case entree
    case sortie

    var id: String { rawValue }

    var libelle: String {
        switch self {
        case .entree: return "Entrée"
        case .sortie: return "Sortie"
        }
    }
}

enum ProjetRendement: String, Codable, CaseIterable, Identifiable {
    case prudent
    case modere
    case optimiste

    var id: String { rawValue }

    var libelle: String {
        switch self {
        case .prudent: return "Prudent"
        case .modere: return "Modéré"
        case .optimiste: return "Optimiste"
        }
    }

    /// Livret A, LDDS, LEP — taux annuel.
    var tauxLivrets: Double {
        switch self {
        case .prudent: return 0.015
        case .modere, .optimiste: return 0.017
        }
    }

    /// PEE, PER, PEA et tout le reste — taux annuel.
    var tauxAutres: Double {
        switch self {
        case .prudent: return 0
        case .modere: return 0.03
        case .optimiste: return 0.05
        }
    }

    /// Valorisation annuelle de l'appartement.
    var tauxValorisationAppart: Double {
        switch self {
        case .prudent: return 0
        case .modere: return 0.01
        case .optimiste: return 0.02
        }
    }
}

/// Répartition des dépenses du compte commun.
enum ProjetPartage: String, Codable, CaseIterable, Identifiable {
    case egal
    case prorata

    var id: String { rawValue }

    var libelle: String {
        switch self {
        case .egal: return "50/50"
        case .prorata: return "Au prorata"
        }
    }
}

// MARK: - YearMonth

/// Mois civil (sans jour). Encodé en entier `AAAAMM` (ex. 202703).
struct YearMonth: Hashable, Comparable, Identifiable, Codable, CustomStringConvertible {
    let year: Int
    /// 1…12
    let month: Int

    init(_ year: Int, _ month: Int) {
        let idx = year * 12 + (month - 1)
        self.year = Int((Double(idx) / 12).rounded(.down))
        self.month = idx - self.year * 12 + 1
    }

    init(index: Int) {
        self.init(0, index + 1)
    }

    /// `AAAAMM` → mois. Un code invalide retombe sur un mois normalisé.
    init(code: Int) {
        self.init(code / 100, code % 100)
    }

    init(date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month], from: date)
        self.init(c.year ?? 2000, c.month ?? 1)
    }

    static var current: YearMonth { YearMonth(date: .now) }

    var code: Int { year * 100 + month }
    /// Index linéaire : différence de deux index = nombre de mois.
    var index: Int { year * 12 + (month - 1) }
    var id: Int { code }

    func adding(months: Int) -> YearMonth { YearMonth(index: index + months) }

    /// Nombre de mois écoulés depuis `other` (négatif si `other` est après).
    func months(since other: YearMonth) -> Int { index - other.index }

    /// Premier jour du mois (calendrier courant).
    var date: Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: 1)) ?? .now
    }

    /// Ex. « mars 2027 ».
    var libelle: String {
        YearMonth.formatter.string(from: date)
    }

    /// Ex. « mars 27 » (axes de graphiques).
    var libelleCourt: String {
        YearMonth.formatterCourt.string(from: date)
    }

    var description: String { String(format: "%04d-%02d", year, month) }

    static func < (lhs: YearMonth, rhs: YearMonth) -> Bool { lhs.index < rhs.index }

    /// Itère de `debut` à `fin` inclus.
    static func range(_ debut: YearMonth, _ fin: YearMonth) -> [YearMonth] {
        guard fin >= debut else { return [debut] }
        return (debut.index...fin.index).map { YearMonth(index: $0) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        self.init(code: try c.decode(Int.self))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(code)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "LLLL yyyy"
        return f
    }()

    private static let formatterCourt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "LLL yy"
        return f
    }()
}

// MARK: - Texte

enum ProjetTexte {
    /// Remplace l'espace des milliers et celui avant « € » / « % » par une espace insécable fine,
    /// pour qu'un montant comme « 12 000 € » ne soit jamais coupé en fin de ligne.
    static func insecable(_ s: String) -> String {
        s.replacingOccurrences(of: #"(?<=\d) (?=\d{3}\b|€|%)"#, with: "\u{202F}", options: .regularExpression)
    }

    /// Minuscules, sans accents.
    static func normaliser(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func contient(_ s: String, unDe motifs: [String]) -> Bool {
        let n = normaliser(s)
        return motifs.contains { n.contains($0) }
    }

    /// Mots alphanumériques normalisés.
    static func mots(_ s: String) -> [String] {
        normaliser(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
}

// MARK: - Format

enum ProjetFormat {
    private static let euros: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = Locale(identifier: "fr_FR")
        f.currencyCode = "EUR"
        f.maximumFractionDigits = 0
        f.minimumFractionDigits = 0
        return f
    }()

    private static let pourcent: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.locale = Locale(identifier: "fr_FR")
        f.maximumFractionDigits = 1
        f.minimumFractionDigits = 0
        return f
    }()

    /// Ex. « 22 950 € » (sans décimales).
    static func euros(_ v: Double) -> String {
        euros.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v.rounded())) €"
    }

    /// `ratio` 0,254 → « 25,4 % ».
    static func pourcent(_ ratio: Double) -> String {
        pourcent.string(from: NSNumber(value: ratio)) ?? "\(Int((ratio * 100).rounded())) %"
    }
}

// MARK: - Paramètres

/// Réglages du module, persistés en JSON dans `ProjetReglages`.
/// Le décodage est tolérant : toute clé absente reprend sa valeur par défaut.
struct ProjetParametres: Codable, Equatable {
    // Global
    var scenario: ProjetScenario = .sansEnfant
    var rendement: ProjetRendement = .prudent
    var partage: ProjetPartage = .egal
    var nomPersonne1: String = "Alex"
    var nomPersonne2: String = "Camille"

    // Épargne
    var plafondLivretA: Double = 22_950
    var epargneDebut: YearMonth = YearMonth(2027, 1)
    var horizon: YearMonth = YearMonth(2032, 12)
    var hausseSalairePct: Double = 1.5
    var partHausseEpargneePct: Double = 50

    // Patrimoine
    var prixAppart: Double = 300_000
    var partAppartPct: Double = 50
    var creditDebut: YearMonth = YearMonth(2028, 9)
    var peeDateInitiale: YearMonth = YearMonth(2026, 1)

    // Crédit
    var creditCapital: Double = 260_000
    var creditDureeAns: Double = 25
    var creditTauxPct: Double = 3.5
    var creditAssurancePct: Double = 0.30

    // Locatif
    var locPrix: Double = 150_000
    var locNotairePct: Double = 8
    var locApport: Double = 30_000
    var locTauxPct: Double = 3.5
    var locDureeAns: Double = 20
    var locAssurancePct: Double = 0.3
    var locLoyer: Double = 750
    var locCharges: Double = 150

    init() {}

    func nom(_ bloc: ProjetBloc) -> String {
        switch bloc {
        case .commun: return "Commun"
        case .personne1: return nomPersonne1
        case .personne2: return nomPersonne2
        }
    }

    /// Bornes du choix d'horizon (fin 2027 → fin 2032).
    static let horizonsPossibles: [YearMonth] = (2027...2032).map { YearMonth($0, 12) }

    private enum CodingKeys: String, CodingKey {
        case scenario, rendement, partage, nomPersonne1, nomPersonne2
        case plafondLivretA, epargneDebut, horizon, hausseSalairePct, partHausseEpargneePct
        case prixAppart, partAppartPct, creditDebut, peeDateInitiale
        case creditCapital, creditDureeAns, creditTauxPct, creditAssurancePct
        case locPrix, locNotairePct, locApport, locTauxPct, locDureeAns, locAssurancePct, locLoyer, locCharges
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProjetParametres()
        func v<T: Decodable>(_ key: CodingKeys, _ defaut: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? defaut
        }
        scenario = v(.scenario, d.scenario)
        rendement = v(.rendement, d.rendement)
        partage = v(.partage, d.partage)
        nomPersonne1 = v(.nomPersonne1, d.nomPersonne1)
        nomPersonne2 = v(.nomPersonne2, d.nomPersonne2)
        plafondLivretA = v(.plafondLivretA, d.plafondLivretA)
        epargneDebut = v(.epargneDebut, d.epargneDebut)
        horizon = v(.horizon, d.horizon)
        hausseSalairePct = v(.hausseSalairePct, d.hausseSalairePct)
        partHausseEpargneePct = v(.partHausseEpargneePct, d.partHausseEpargneePct)
        prixAppart = v(.prixAppart, d.prixAppart)
        partAppartPct = v(.partAppartPct, d.partAppartPct)
        creditDebut = v(.creditDebut, d.creditDebut)
        peeDateInitiale = v(.peeDateInitiale, d.peeDateInitiale)
        creditCapital = v(.creditCapital, d.creditCapital)
        creditDureeAns = v(.creditDureeAns, d.creditDureeAns)
        creditTauxPct = v(.creditTauxPct, d.creditTauxPct)
        creditAssurancePct = v(.creditAssurancePct, d.creditAssurancePct)
        locPrix = v(.locPrix, d.locPrix)
        locNotairePct = v(.locNotairePct, d.locNotairePct)
        locApport = v(.locApport, d.locApport)
        locTauxPct = v(.locTauxPct, d.locTauxPct)
        locDureeAns = v(.locDureeAns, d.locDureeAns)
        locAssurancePct = v(.locAssurancePct, d.locAssurancePct)
        locLoyer = v(.locLoyer, d.locLoyer)
        locCharges = v(.locCharges, d.locCharges)
    }
}

// MARK: - Budget

struct ProjetLigneBudgetData: Hashable {
    var scenario: ProjetScenario
    var bloc: ProjetBloc
    var sens: ProjetSens
    var poste: String
    var montant: Double
}

struct ProjetBudgetResultat: Equatable {
    /// Somme des sorties du bloc Commun.
    var commun: Double = 0
    /// Lignes communes « prêt » / « mensualité ».
    var pret: Double = 0
    var entreesPersonne1: Double = 0
    var entreesPersonne2: Double = 0
    var sortiesPersoPersonne1: Double = 0
    var sortiesPersoPersonne2: Double = 0
    var epargnePersonne1: Double = 0
    var epargnePersonne2: Double = 0
    /// Entrées de la personne 1 dont le poste contient « salaire » (base de la hausse annuelle).
    var salairePersonne1: Double = 0
    /// Part de la personne 1 dans le compte commun (0,5 en 50/50).
    var quotePersonne1: Double = 0.5

    var revenus: Double { entreesPersonne1 + entreesPersonne2 }
    var partPret: Double { revenus > 0 ? pret / revenus : 0 }
    var epargneFoyer: Double { epargnePersonne1 + epargnePersonne2 }

    func entrees(_ bloc: ProjetBloc) -> Double {
        switch bloc {
        case .commun: return 0
        case .personne1: return entreesPersonne1
        case .personne2: return entreesPersonne2
        }
    }

    /// Sorties personnelles saisies (hors versement au commun).
    func sortiesPerso(_ bloc: ProjetBloc) -> Double {
        switch bloc {
        case .commun: return 0
        case .personne1: return sortiesPersoPersonne1
        case .personne2: return sortiesPersoPersonne2
        }
    }

    func epargne(_ bloc: ProjetBloc) -> Double {
        switch bloc {
        case .commun: return 0
        case .personne1: return epargnePersonne1
        case .personne2: return epargnePersonne2
        }
    }

    /// Versement calculé au compte commun (ligne automatique non modifiable).
    func versementCommun(_ bloc: ProjetBloc) -> Double {
        switch bloc {
        case .commun: return 0
        case .personne1: return commun * quotePersonne1
        case .personne2: return commun * (1 - quotePersonne1)
        }
    }

    func resteAVivre(_ bloc: ProjetBloc) -> Double {
        entrees(bloc) - sortiesPerso(bloc) - versementCommun(bloc)
    }
}

enum ProjetBudgetCalcul {
    static func estPret(_ poste: String) -> Bool {
        ProjetTexte.contient(poste, unDe: ["pret", "mensualite"])
    }

    static func estEpargne(_ poste: String) -> Bool {
        ProjetTexte.contient(poste, unDe: ["epargne"])
    }

    static func estSalaire(_ poste: String) -> Bool {
        ProjetTexte.contient(poste, unDe: ["salaire"])
    }

    static func calculer(
        lignes: [ProjetLigneBudgetData],
        scenario: ProjetScenario,
        partage: ProjetPartage
    ) -> ProjetBudgetResultat {
        var r = ProjetBudgetResultat()
        for l in lignes where l.scenario == scenario {
            switch (l.bloc, l.sens) {
            case (.commun, .sortie):
                r.commun += l.montant
                if estPret(l.poste) { r.pret += l.montant }
            case (.commun, .entree):
                break
            case (.personne1, .entree):
                r.entreesPersonne1 += l.montant
                if estSalaire(l.poste) { r.salairePersonne1 += l.montant }
            case (.personne2, .entree):
                r.entreesPersonne2 += l.montant
            case (.personne1, .sortie):
                r.sortiesPersoPersonne1 += l.montant
                if estEpargne(l.poste) { r.epargnePersonne1 += l.montant }
            case (.personne2, .sortie):
                r.sortiesPersoPersonne2 += l.montant
                if estEpargne(l.poste) { r.epargnePersonne2 += l.montant }
            }
        }
        switch partage {
        case .egal:
            r.quotePersonne1 = 0.5
        case .prorata:
            r.quotePersonne1 = r.revenus > 0 ? r.entreesPersonne1 / r.revenus : 0.5
        }
        return r
    }
}

// MARK: - Comptes d'épargne

enum ProjetComptes {
    static let livretA = "Livret A"
    static let pea = "PEA"
    static let pee = "PEE"
    static let peeBloque = "PEE bloqué"
    static let peeLibere = "PEE libéré"

    static func cle(_ compte: String) -> String { ProjetTexte.normaliser(compte) }

    static func estPEE(_ compte: String) -> Bool { cle(compte) == cle(pee) }

    /// Livret A, LDDS, LEP (taux réglementés).
    static func estLivret(_ compte: String) -> Bool {
        let m = ProjetTexte.mots(compte)
        return m.contains("livret") || m.contains("ldds") || m.contains("ldd") || m.contains("lep")
    }

    /// Bloqué si le nom contient PEE / PER / salari, sauf « PEE libéré ».
    static func estBloque(_ compte: String) -> Bool {
        if cle(compte) == cle(peeLibere) { return false }
        let m = ProjetTexte.mots(compte)
        return m.contains("pee") || m.contains("per") || cle(compte).contains("salari")
    }

    /// Libellé unique des comptes bloqués (PEE bloqué, PER…) à l'affichage.
    static let groupeBloque = "PEE + PER"

    /// Comptes à afficher : les comptes disponibles, puis les comptes bloqués regroupés en une seule entrée.
    static func affiches(_ comptes: [String]) -> [String] {
        let disponibles = comptes.filter { !estBloque($0) }
        return comptes.contains(where: estBloque) ? disponibles + [groupeBloque] : disponibles
    }
}

struct ProjetMouvementData: Hashable {
    var mois: YearMonth
    var compte: String
    var montant: Double
    var libelle: String
}

/// Taux annuels de rendement appliqués à la projection.
struct ProjetTaux: Equatable {
    var livrets: Double
    var autres: Double

    static func pour(_ r: ProjetRendement) -> ProjetTaux {
        ProjetTaux(livrets: r.tauxLivrets, autres: r.tauxAutres)
    }

    static func mensuel(_ annuel: Double) -> Double {
        pow(1 + annuel, 1.0 / 12.0) - 1
    }
}

struct ProjetMoisProjection: Identifiable, Equatable {
    var mois: YearMonth
    /// Soldes de fin de mois par compte affiché (PEE éclaté en « PEE bloqué » / « PEE libéré »).
    var soldes: [String: Double] {
        didSet { bloque = Self.sommeBloquee(soldes) }
    }
    var epargneMensuelle: Double = 0
    var versementLivretA: Double = 0
    var versementPEA: Double = 0
    /// Somme des comptes bloqués, calculée une fois (lue à chaque cellule et point de graphique).
    private(set) var bloque: Double

    init(mois: YearMonth, soldes: [String: Double], epargneMensuelle: Double = 0,
         versementLivretA: Double = 0, versementPEA: Double = 0) {
        self.mois = mois
        self.soldes = soldes
        self.epargneMensuelle = epargneMensuelle
        self.versementLivretA = versementLivretA
        self.versementPEA = versementPEA
        self.bloque = Self.sommeBloquee(soldes)
    }

    private static func sommeBloquee(_ soldes: [String: Double]) -> Double {
        soldes.filter { ProjetComptes.estBloque($0.key) }.values.reduce(0, +)
    }

    var id: Int { mois.code }

    func solde(_ compte: String) -> Double { soldes[compte] ?? 0 }
    /// Solde d'une entrée de `ProjetComptes.affiches` (le groupe bloqué cumule PEE bloqué et PER).
    func soldeAffiche(_ compte: String) -> Double {
        compte == ProjetComptes.groupeBloque ? bloque : solde(compte)
    }
    var total: Double { soldes.values.reduce(0, +) }
    var disponible: Double { total - bloque }
}

struct ProjetMomentCle: Identifiable, Equatable {
    enum Genre: Equatable {
        case mouvements
        case plafondLivretA
        case liberationPEE(montant: Double)
    }

    let id = UUID()
    var mois: YearMonth
    var genre: Genre
    var titre: String
    var details: [String]
    /// Soldes en fin de mois.
    var soldes: [String: Double]

    static func == (a: ProjetMomentCle, b: ProjetMomentCle) -> Bool {
        a.mois == b.mois && a.genre == b.genre && a.titre == b.titre && a.details == b.details && a.soldes == b.soldes
    }
}

struct ProjetProjection: Equatable {
    var mois: [ProjetMoisProjection]
    /// Comptes dans l'ordre d'affichage.
    var comptes: [String]
    var moments: [ProjetMomentCle]
    /// Somme des sorties dont le libellé contient « achat » ou « apport » (valeur positive).
    var apportDebloque: Double

    var debut: ProjetMoisProjection? { mois.first }
    var fin: ProjetMoisProjection? { mois.last }

    /// État en fin de mois au plus tard à `m` (nil si avant le début).
    func etat(au m: YearMonth) -> ProjetMoisProjection? {
        guard let first = mois.first, m >= first.mois else { return nil }
        let i = min(m.months(since: first.mois), mois.count - 1)
        return mois[i]
    }

    var disponibleDebut: Double { debut?.disponible ?? 0 }
    var disponibleHorizon: Double { fin?.disponible ?? 0 }
    var bloqueHorizon: Double { fin?.bloque ?? 0 }
    var totalDebut: Double { debut?.total ?? 0 }
    var totalHorizon: Double { fin?.total ?? 0 }

    /// Épargne disponible projetée en décembre de chaque année couverte.
    var disponibleDecembres: [(annee: Int, disponible: Double)] {
        mois.filter { $0.mois.month == 12 }.map { ($0.mois.year, $0.disponible) }
    }

    static func == (a: ProjetProjection, b: ProjetProjection) -> Bool {
        a.mois == b.mois && a.comptes == b.comptes && a.apportDebloque == b.apportDebloque && a.moments == b.moments
    }
}

enum ProjetProjectionCalcul {
    private struct Tranche {
        var mois: YearMonth
        var montant: Double
    }

    /// Épargne mensuelle de l'année `annee` :
    /// `base + salaire × ((1 + hausse)^(année − année de début) − 1) × part épargnée`.
    static func epargneMensuelle(
        annee: Int,
        base: Double,
        salaire: Double,
        parametres p: ProjetParametres
    ) -> Double {
        let n = Double(max(0, annee - p.epargneDebut.year))
        let hausse = salaire * (pow(1 + p.hausseSalairePct / 100, n) - 1)
        return base + hausse * p.partHausseEpargneePct / 100
    }

    /// Projection mois par mois de l'épargne de la personne 1 jusqu'à l'horizon.
    /// - Parameters:
    ///   - epargneBase: épargne mensuelle de la personne 1 dans le scénario (lignes « épargne »).
    ///   - salaire: salaire de la personne 1 (base de la hausse annuelle).
    static func projeter(
        mouvements: [ProjetMouvementData],
        parametres p: ProjetParametres,
        epargneBase: Double,
        salaire: Double,
        taux: ProjetTaux
    ) -> ProjetProjection {
        let tries = mouvements.sorted { $0.mois < $1.mois }
        let debut = tries.first?.mois ?? min(YearMonth.current, p.epargneDebut)
        let fin = max(p.horizon, debut)

        // Nom affiché par clé normalisée, dans l'ordre d'apparition.
        var ordre: [String] = []
        var noms: [String: String] = [:]
        func declarer(_ compte: String) {
            let k = ProjetComptes.cle(compte)
            guard noms[k] == nil else { return }
            noms[k] = compte
            ordre.append(k)
        }
        let clePEE = ProjetComptes.cle(ProjetComptes.pee)
        let cleLibere = ProjetComptes.cle(ProjetComptes.peeLibere)
        let cleLivretA = ProjetComptes.cle(ProjetComptes.livretA)
        let clePEA = ProjetComptes.cle(ProjetComptes.pea)
        for m in tries {
            if ProjetComptes.estPEE(m.compte) {
                declarer(ProjetComptes.peeBloque)
                declarer(ProjetComptes.peeLibere)
            } else {
                declarer(m.compte)
            }
        }
        declarer(ProjetComptes.livretA)
        declarer(ProjetComptes.pea)
        let cleBloque = ProjetComptes.cle(ProjetComptes.peeBloque)

        var soldes: [String: Double] = [:]          // hors PEE bloqué
        var tranches: [Tranche] = []
        var parMois: [YearMonth: [ProjetMouvementData]] = [:]
        for m in tries { parMois[m.mois, default: []].append(m) }

        let tauxLivret = ProjetTaux.mensuel(taux.livrets)
        let tauxAutres = ProjetTaux.mensuel(taux.autres)

        var resultat: [ProjetMoisProjection] = []
        var moments: [ProjetMomentCle] = []
        var livretAFinPrecedente = 0.0

        func photo() -> [String: Double] {
            var s: [String: Double] = [:]
            for k in ordre {
                let nom = noms[k] ?? k
                if k == cleBloque {
                    s[nom] = tranches.reduce(0) { $0 + $1.montant }
                } else {
                    s[nom] = soldes[k] ?? 0
                }
            }
            return s
        }

        for mois in YearMonth.range(debut, fin) {
            // 1. Rendement (sauf premier mois), sur les soldes positifs.
            if mois != debut {
                for (k, v) in soldes where v > 0 {
                    let t = ProjetComptes.estLivret(noms[k] ?? k) ? tauxLivret : tauxAutres
                    soldes[k] = v * (1 + t)
                }
                for i in tranches.indices where tranches[i].montant > 0 {
                    tranches[i].montant *= (1 + tauxAutres)
                }
            }

            // 2. Mouvements du mois.
            let mvts = parMois[mois] ?? []
            for mv in mvts {
                let k = ProjetComptes.cle(mv.compte)
                if k == clePEE {
                    if mv.montant > 0 {
                        // Le solde de départ (premier mois) est daté de `peeDateInitiale`.
                        let date = mois == debut ? p.peeDateInitiale : mois
                        tranches.append(Tranche(mois: date, montant: mv.montant))
                        tranches.sort { $0.mois < $1.mois }
                    } else if mv.montant < 0 {
                        var reste = -mv.montant
                        while reste > 0.000_001, !tranches.isEmpty {
                            let pris = min(reste, tranches[0].montant)
                            tranches[0].montant -= pris
                            reste -= pris
                            if tranches[0].montant <= 0.000_001 { tranches.removeFirst() }
                        }
                        if reste > 0.000_001 {
                            soldes[cleLibere, default: 0] -= reste
                        }
                    }
                } else {
                    soldes[k, default: 0] += mv.montant
                }
            }

            // Libération des tranches de PEE à 5 ans.
            var libere = 0.0
            tranches.removeAll { t in
                if t.mois.adding(months: 60) <= mois {
                    libere += t.montant
                    return true
                }
                return false
            }
            if libere > 0 { soldes[cleLibere, default: 0] += libere }

            // 3. Épargne mensuelle : Livret A jusqu'au plafond, surplus sur le PEA.
            var ep = 0.0, versLivret = 0.0, versPEA = 0.0
            if mois >= p.epargneDebut {
                ep = epargneMensuelle(annee: mois.year, base: epargneBase, salaire: salaire, parametres: p)
                if ep > 0 {
                    let place = max(0, p.plafondLivretA - (soldes[cleLivretA] ?? 0))
                    versLivret = min(ep, place)
                    versPEA = ep - versLivret
                    soldes[cleLivretA, default: 0] += versLivret
                    soldes[clePEA, default: 0] += versPEA
                }
            }

            let s = photo()
            resultat.append(ProjetMoisProjection(
                mois: mois, soldes: s, epargneMensuelle: ep,
                versementLivretA: versLivret, versementPEA: versPEA
            ))

            // Moments clés.
            if !mvts.isEmpty {
                moments.append(ProjetMomentCle(
                    mois: mois, genre: .mouvements,
                    titre: mvts.count == 1 ? "1 mouvement" : "\(mvts.count) mouvements",
                    details: mvts.map { "\($0.libelle) : \(montantSigne($0.montant)) (\($0.compte))" },
                    soldes: s
                ))
            }
            let livretA = soldes[cleLivretA] ?? 0
            if livretAFinPrecedente < p.plafondLivretA - 0.005, livretA >= p.plafondLivretA - 0.005 {
                moments.append(ProjetMomentCle(
                    mois: mois, genre: .plafondLivretA,
                    titre: "Livret A au plafond (\(ProjetFormat.euros(p.plafondLivretA)))",
                    details: ["À partir du mois suivant, l'épargne mensuelle va sur le PEA."],
                    soldes: s
                ))
            }
            livretAFinPrecedente = livretA
            if libere > 0 {
                moments.append(ProjetMomentCle(
                    mois: mois, genre: .liberationPEE(montant: libere),
                    titre: "Libération d'une tranche de PEE",
                    details: ["\(ProjetFormat.euros(libere)) passent en « PEE libéré » (disponible)."],
                    soldes: s
                ))
            }
        }

        let apport = mouvements
            .filter { $0.montant < 0 && ProjetTexte.contient($0.libelle, unDe: ["achat", "apport"]) }
            .reduce(0) { $0 - $1.montant }

        return ProjetProjection(
            mois: resultat,
            comptes: ordre.map { noms[$0] ?? $0 },
            moments: moments,
            apportDebloque: apport
        )
    }

    private static func montantSigne(_ v: Double) -> String {
        (v >= 0 ? "+" : "−") + ProjetFormat.euros(abs(v))
    }
}

// MARK: - Crédit

struct ProjetCreditResultat: Equatable {
    var capital: Double
    var dureeMois: Int
    var mensualiteHorsAssurance: Double
    var assuranceMensuelle: Double
    var coutInterets: Double
    var coutAssurance: Double
    /// Capital restant dû en fin de chaque année de crédit (année 1…n).
    var capitalRestantParAnnee: [Double]

    var mensualiteTotale: Double { mensualiteHorsAssurance + assuranceMensuelle }
    var coutTotal: Double { coutInterets + coutAssurance }

    /// Part des revenus mensuels consacrée à la mensualité totale.
    func partRevenus(_ revenus: Double) -> Double {
        revenus > 0 ? mensualiteTotale / revenus : 0
    }

    /// Écart avec la mensualité prévue au budget (positif = plus cher que le budget).
    func ecart(avecBudget pret: Double) -> Double {
        mensualiteTotale - pret
    }
}

enum ProjetCreditCalcul {
    /// `M = C·i / (1 − (1+i)^−n)`, i = taux annuel / 12.
    static func mensualite(capital c: Double, tauxAnnuelPct: Double, dureeMois n: Int) -> Double {
        guard n > 0, c > 0 else { return 0 }
        let i = tauxAnnuelPct / 100 / 12
        guard i > 0 else { return c / Double(n) }
        return c * i / (1 - pow(1 + i, -Double(n)))
    }

    /// Capital restant dû après k mensualités : `C(1+i)^k − M((1+i)^k − 1)/i`.
    static func capitalRestantDu(capital c: Double, tauxAnnuelPct: Double, dureeMois n: Int, apres k: Int) -> Double {
        guard n > 0, c > 0 else { return 0 }
        let k = min(max(k, 0), n)
        let m = mensualite(capital: c, tauxAnnuelPct: tauxAnnuelPct, dureeMois: n)
        let i = tauxAnnuelPct / 100 / 12
        guard i > 0 else { return max(0, c - m * Double(k)) }
        let f = pow(1 + i, Double(k))
        return max(0, c * f - m * (f - 1) / i)
    }

    static func calculer(capital: Double, dureeAns: Double, tauxPct: Double, assurancePct: Double) -> ProjetCreditResultat {
        let n = max(0, Int((dureeAns * 12).rounded()))
        let m = mensualite(capital: capital, tauxAnnuelPct: tauxPct, dureeMois: n)
        let ass = capital * assurancePct / 100 / 12
        let annees = n / 12 + (n % 12 > 0 ? 1 : 0)
        let crd = (0..<annees).map {
            capitalRestantDu(capital: capital, tauxAnnuelPct: tauxPct, dureeMois: n, apres: min(n, ($0 + 1) * 12))
        }
        return ProjetCreditResultat(
            capital: capital,
            dureeMois: n,
            mensualiteHorsAssurance: m,
            assuranceMensuelle: ass,
            coutInterets: max(0, m * Double(n) - capital),
            coutAssurance: ass * Double(n),
            capitalRestantParAnnee: crd
        )
    }

    static func calculer(_ p: ProjetParametres) -> ProjetCreditResultat {
        calculer(capital: p.creditCapital, dureeAns: p.creditDureeAns, tauxPct: p.creditTauxPct, assurancePct: p.creditAssurancePct)
    }
}

// MARK: - Patrimoine

struct ProjetPatrimoinePoint: Identifiable, Equatable {
    var mois: YearMonth
    var epargne: Double
    var valeurAppart: Double
    var capitalRestantDu: Double
    /// Part × (valeur − capital restant dû).
    var appartNet: Double

    var id: Int { mois.code }
    var total: Double { epargne + appartNet }
}

enum ProjetPatrimoineCalcul {
    static func calculer(
        projection: ProjetProjection,
        parametres p: ProjetParametres,
        rendement: ProjetRendement
    ) -> [ProjetPatrimoinePoint] {
        let n = max(0, Int((p.creditDureeAns * 12).rounded()))
        let g = rendement.tauxValorisationAppart
        let part = p.partAppartPct / 100
        return YearMonth.range(p.creditDebut, max(p.horizon, p.creditDebut)).map { m in
            let k = m.months(since: p.creditDebut)
            let valeur = p.prixAppart * pow(1 + g, Double(k) / 12)
            let crd = ProjetCreditCalcul.capitalRestantDu(
                capital: p.creditCapital, tauxAnnuelPct: p.creditTauxPct, dureeMois: n, apres: k
            )
            return ProjetPatrimoinePoint(
                mois: m,
                epargne: projection.etat(au: m)?.total ?? 0,
                valeurAppart: valeur,
                capitalRestantDu: crd,
                appartNet: part * (valeur - crd)
            )
        }
    }
}

// MARK: - Locatif

struct ProjetLocatifResultat: Equatable {
    /// Prix + frais de notaire.
    var coutAcquisition: Double
    var emprunt: Double
    var mensualite: Double
    var assuranceMensuelle: Double
    var cashflow: Double
    var rendementBrut: Double
    var endettement: Double

    /// Seuil HCSF.
    static let seuilEndettement = 0.35

    var endettementOK: Bool { endettement <= Self.seuilEndettement }

    var explicationEndettement: String {
        let taux = ProjetFormat.pourcent(endettement)
        if endettementOK {
            return "Avec ce projet, l'endettement du foyer serait de \(taux) : sous la limite de 35 % que les banques appliquent (en comptant 70 % du loyer comme revenu)."
        }
        return "Avec ce projet, l'endettement du foyer monterait à \(taux) : au-dessus de la limite de 35 %. Il faudrait plus d'apport, un loyer plus élevé ou un prix plus bas."
    }
}

enum ProjetLocatifCalcul {
    /// - Parameters:
    ///   - pretActuel: mensualité actuelle (lignes « prêt » du budget commun).
    ///   - revenusFoyer: revenus mensuels du foyer.
    static func calculer(_ p: ProjetParametres, pretActuel: Double, revenusFoyer: Double) -> ProjetLocatifResultat {
        let cout = p.locPrix * (1 + p.locNotairePct / 100)
        let emprunt = max(0, cout - p.locApport)
        let n = max(0, Int((p.locDureeAns * 12).rounded()))
        let m = ProjetCreditCalcul.mensualite(capital: emprunt, tauxAnnuelPct: p.locTauxPct, dureeMois: n)
        let ass = emprunt * p.locAssurancePct / 100 / 12
        let cashflow = p.locLoyer - m - ass - p.locCharges
        let rendement = cout > 0 ? 12 * p.locLoyer / cout : 0
        let denominateur = revenusFoyer + 0.7 * p.locLoyer
        let endettement = denominateur > 0 ? (pretActuel + m + ass) / denominateur : 0
        return ProjetLocatifResultat(
            coutAcquisition: cout,
            emprunt: emprunt,
            mensualite: m,
            assuranceMensuelle: ass,
            cashflow: cashflow,
            rendementBrut: rendement,
            endettement: endettement
        )
    }
}

// MARK: - Simulation complète

/// Regroupe tous les résultats du module pour un jeu de données et de réglages.
struct ProjetSimulation {
    let parametres: ProjetParametres
    let budget: ProjetBudgetResultat
    let projection: ProjetProjection
    let patrimoine: [ProjetPatrimoinePoint]
    let credit: ProjetCreditResultat
    let locatif: ProjetLocatifResultat

    init(lignes: [ProjetLigneBudgetData], mouvements: [ProjetMouvementData], parametres p: ProjetParametres, taux: ProjetTaux? = nil) {
        parametres = p
        budget = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: p.scenario, partage: p.partage)
        projection = ProjetProjectionCalcul.projeter(
            mouvements: mouvements,
            parametres: p,
            epargneBase: budget.epargnePersonne1,
            salaire: budget.salairePersonne1,
            taux: taux ?? ProjetTaux.pour(p.rendement)
        )
        patrimoine = ProjetPatrimoineCalcul.calculer(projection: projection, parametres: p, rendement: p.rendement)
        credit = ProjetCreditCalcul.calculer(p)
        locatif = ProjetLocatifCalcul.calculer(p, pretActuel: budget.pret, revenusFoyer: budget.revenus)
    }
}

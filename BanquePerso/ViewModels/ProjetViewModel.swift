import Foundation
import SwiftData
import SwiftUI

/// Coordinateur du module « Projet immo & épargne » (un par ouverture de l'écran, profil actif).
@Observable
@MainActor
final class ProjetViewModel {

    enum Section: String, CaseIterable, Identifiable {
        case ensemble, budget, epargne, credit, locatif, aFaire

        var id: String { rawValue }

        var titre: String {
            switch self {
            case .ensemble: return "Vue d'ensemble"
            case .budget: return "Budget"
            case .epargne: return "Épargne"
            case .credit: return "Crédit"
            case .locatif: return "Locatif"
            case .aFaire: return "À faire"
            }
        }

        var icone: String {
            switch self {
            case .ensemble: return "square.grid.2x2.fill"
            case .budget: return "list.bullet.rectangle.fill"
            case .epargne: return "banknote.fill"
            case .credit: return "house.fill"
            case .locatif: return "key.fill"
            case .aFaire: return "checklist"
            }
        }
    }

    // MARK: - État

    var section: Section = .ensemble
    /// Masquage des montants (préférence globale de l'app).
    var masquer = false

    private(set) var lignes: [ProjetLigneBudget] = []
    private(set) var mouvements: [ProjetMouvementEpargne] = []
    private(set) var taches: [ProjetTache] = []
    private(set) var simulation: ProjetSimulation

    /// Réglages persistés. Toute modification recalcule et sauvegarde.
    var parametres: ProjetParametres {
        didSet {
            guard parametres != oldValue else { return }
            reglages.parametres = parametres
            // Scénario, rendement et partage : on regarde l'exemple, on ne le modifie pas.
            var avant = oldValue
            (avant.scenario, avant.rendement, avant.partage) = (parametres.scenario, parametres.rendement, parametres.partage)
            if avant != parametres { marquerPersonnel() }
            context.safeSave(origin: "ProjetViewModel.parametres")
            recalculer()
        }
    }

    private let context: ModelContext
    private var reglages: ProjetReglages
    let profileId: UUID

    init(context: ModelContext, profileId: UUID) {
        self.context = context
        self.profileId = profileId
        let r = ProjetSeed.seedIfNeeded(context: context)
        self.reglages = r
        let p = r.parametres
        self.parametres = p
        self.simulation = ProjetSimulation(lignes: [], mouvements: [], parametres: p)
        recharger()
    }

    // MARK: - Chargement

    func recharger() {
        lignes = (try? context.fetch(FetchDescriptor<ProjetLigneBudget>(sortBy: [SortDescriptor(\.ordre)]))) ?? []
        mouvements = ((try? context.fetch(FetchDescriptor<ProjetMouvementEpargne>())) ?? [])
            .sorted { ($0.moisCode, $0.compte) < ($1.moisCode, $1.compte) }
        taches = (try? context.fetch(FetchDescriptor<ProjetTache>(sortBy: [SortDescriptor(\.ordre)]))) ?? []
        recalculer()
    }

    func recalculer() {
        simulation = ProjetSimulation(
            lignes: lignes.map(\.data),
            mouvements: mouvements.map(\.data),
            parametres: parametres
        )
    }

    // MARK: - Raccourcis

    var budget: ProjetBudgetResultat { simulation.budget }
    var projection: ProjetProjection { simulation.projection }

    /// Chiffres d'exemple, jamais modifiés.
    var estExemple: Bool { reglages.seedVersion == ProjetSeed.exemple }

    /// Dès la première modification, un import de sauvegarde ne doit plus remplacer le module.
    private func marquerPersonnel() {
        if estExemple { reglages.seedVersion = ProjetSeed.version }
    }

    func nom(_ bloc: ProjetBloc) -> String { parametres.nom(bloc) }

    /// État de l'épargne au mois courant (ou au premier mois projeté si on est avant).
    var etatAujourdhui: ProjetMoisProjection? {
        projection.etat(au: .current) ?? projection.debut
    }

    func lignes(bloc: ProjetBloc, scenario: ProjetScenario? = nil) -> [ProjetLigneBudget] {
        let s = scenario ?? parametres.scenario
        return lignes.filter { $0.scenario == s && $0.bloc == bloc }
            .sorted { ($0.sens == .entree ? 0 : 1, $0.ordre) < ($1.sens == .entree ? 0 : 1, $1.ordre) }
    }

    /// Montant formaté, masqué si la préférence est active.
    func eur(_ v: Double) -> String {
        masquer ? "•••• €" : ProjetFormat.euros(v)
    }

    // MARK: - Budget (CRUD)

    struct BrouillonLigne {
        var bloc: ProjetBloc = .commun
        var sens: ProjetSens = .sortie
        var poste: String = ""
        var montant: Double = 0
        var deuxScenarios: Bool = true
    }

    /// Ligne jumelle dans l'autre scénario (même bloc, sens et poste).
    private func jumelle(de ligne: ProjetLigneBudget) -> ProjetLigneBudget? {
        lignes.first {
            $0.id != ligne.id && $0.scenario != ligne.scenario && $0.bloc == ligne.bloc
                && $0.sens == ligne.sens && ProjetTexte.normaliser($0.poste) == ProjetTexte.normaliser(ligne.poste)
        }
    }

    func aUneJumelle(_ ligne: ProjetLigneBudget) -> Bool { jumelle(de: ligne) != nil }

    func enregistrer(_ b: BrouillonLigne, existante: ProjetLigneBudget?) {
        let poste = b.poste.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !poste.isEmpty else { return }
        let scenario = existante?.scenario ?? parametres.scenario
        let ordreMax = (lignes.map(\.ordre).max() ?? 0) + 1

        func appliquer(_ l: ProjetLigneBudget) {
            l.bloc = b.bloc
            l.sens = b.sens
            l.poste = poste
            l.montant = b.montant
        }

        let twin = existante.flatMap { jumelle(de: $0) }
        if let existante {
            appliquer(existante)
        } else {
            context.insert(ProjetLigneBudget(scenario: scenario, bloc: b.bloc, sens: b.sens, poste: poste, montant: b.montant, ordre: ordreMax))
        }
        if b.deuxScenarios {
            let autre: ProjetScenario = scenario == .sansEnfant ? .avecEnfant : .sansEnfant
            if let twin {
                appliquer(twin)
            } else {
                context.insert(ProjetLigneBudget(scenario: autre, bloc: b.bloc, sens: b.sens, poste: poste, montant: b.montant, ordre: existante?.ordre ?? ordreMax))
            }
        }
        marquerPersonnel()
        context.safeSave(origin: "ProjetViewModel.enregistrerLigne")
        recharger()
    }

    func supprimer(_ ligne: ProjetLigneBudget, deuxScenarios: Bool) {
        if deuxScenarios, let twin = jumelle(de: ligne) { context.delete(twin) }
        context.delete(ligne)
        marquerPersonnel()
        context.safeSave(origin: "ProjetViewModel.supprimerLigne")
        recharger()
    }

    // MARK: - Mouvements (CRUD)

    struct BrouillonMouvement {
        var mois: YearMonth = .current
        var compte: String = ProjetComptes.livretA
        var montant: Double = 0
        var libelle: String = ""
    }

    /// Comptes connus (pour les suggestions de saisie).
    var comptesConnus: [String] {
        var vus = Set<String>()
        var res: [String] = []
        for c in mouvements.map(\.compte) + [ProjetComptes.livretA, "LDDS", ProjetComptes.pea, ProjetComptes.pee] {
            let k = ProjetComptes.cle(c)
            if vus.insert(k).inserted { res.append(c) }
        }
        return res
    }

    func enregistrer(_ b: BrouillonMouvement, existant: ProjetMouvementEpargne?) {
        let compte = b.compte.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !compte.isEmpty else { return }
        if let existant {
            existant.mois = b.mois
            existant.compte = compte
            existant.montant = b.montant
            existant.libelle = b.libelle
        } else {
            context.insert(ProjetMouvementEpargne(mois: b.mois, compte: compte, montant: b.montant, libelle: b.libelle))
        }
        marquerPersonnel()
        context.safeSave(origin: "ProjetViewModel.enregistrerMouvement")
        recharger()
    }

    func supprimer(_ m: ProjetMouvementEpargne) {
        context.delete(m)
        marquerPersonnel()
        context.safeSave(origin: "ProjetViewModel.supprimerMouvement")
        recharger()
    }

    // MARK: - Tâches

    var tachesParPeriode: [(periode: String, taches: [ProjetTache])] {
        var ordre: [String] = []
        var groupes: [String: [ProjetTache]] = [:]
        for t in taches {
            if groupes[t.periode] == nil { ordre.append(t.periode) }
            groupes[t.periode, default: []].append(t)
        }
        return ordre.map { ($0, groupes[$0] ?? []) }
    }

    var progressionTaches: Double {
        taches.isEmpty ? 0 : Double(taches.filter(\.faite).count) / Double(taches.count)
    }

    func basculer(_ t: ProjetTache) {
        t.faite.toggle()
        context.safeSave(origin: "ProjetViewModel.basculerTache")
        taches = taches.map { $0 }
        ProjetNotifications.reprogrammer(taches: taches, profileId: profileId)
    }

    // MARK: - Soldes réels (Enable Banking / Finary)

    /// Propositions de remplacement des soldes de départ par les soldes réels synchronisés.
    func propositionsSoldesReels(accounts: [Account], finary: [FinaryAccount]) -> [ProjetSoldesReels.Proposition] {
        let sources = accounts.filter { !$0.isHidden }.map { ProjetSoldesReels.Source(nom: $0.name, solde: $0.balance, origine: "Banque") }
            + finary.filter { !$0.isHidden }.map { ProjetSoldesReels.Source(nom: $0.name, solde: $0.balance, origine: "Finary") }
        return ProjetSoldesReels.propositions(sources: sources, mouvements: mouvements.map(\.data))
    }

    /// Remplace le solde de départ du compte par le solde réel.
    func appliquer(_ p: ProjetSoldesReels.Proposition) {
        let debut = projection.debut?.mois ?? .current
        let cle = ProjetComptes.cle(p.compte)
        if let m = mouvements.first(where: { $0.mois == debut && ProjetComptes.cle($0.compte) == cle && $0.montant > 0 }) {
            m.montant = p.soldeReel
            m.libelle = "Solde réel (\(p.source.origine), \(Date.now.shortDateLabel))"
        } else {
            context.insert(ProjetMouvementEpargne(
                mois: debut, compte: p.compte, montant: p.soldeReel,
                libelle: "Solde réel (\(p.source.origine), \(Date.now.shortDateLabel))"
            ))
        }
        marquerPersonnel()
        context.safeSave(origin: "ProjetViewModel.appliquerSoldeReel")
        recharger()
    }

    // MARK: - Réinitialisation

    /// Supprime toutes les données du module et réinsère les données de départ.
    func reinitialiser() {
        for l in lignes { context.delete(l) }
        for m in mouvements { context.delete(m) }
        for t in taches { context.delete(t) }
        context.delete(reglages)
        context.safeSave(origin: "ProjetViewModel.reinitialiser")
        reglages = ProjetSeed.seedIfNeeded(context: context)
        parametres = reglages.parametres
        recharger()
        ProjetNotifications.reprogrammer(taches: taches, profileId: profileId)
    }
}

// MARK: - Résumé pour l'accueil

struct ProjetApercu: Equatable {
    let disponible: Double
    let horizon: YearMonth
    let aFaire: Int

    /// `nil` tant que le module n'a jamais été ouvert, ou n'a que les chiffres d'exemple. Ne crée rien.
    @MainActor
    static func charger(context: ModelContext) -> ProjetApercu? {
        do {
            guard let reglages = try context.fetch(FetchDescriptor<ProjetReglages>()).first,
                  reglages.seedVersion != ProjetSeed.exemple else { return nil }
            let lignes = try context.fetch(FetchDescriptor<ProjetLigneBudget>(sortBy: [SortDescriptor(\.ordre)]))
            let anciens = ProjetBloc.correspondance(blocs: lignes.map(\.blocRaw), parametres: reglages.parametres)
            let simulation = ProjetSimulation(
                lignes: lignes.map { ligne in
                    var data = ligne.data
                    if let bloc = anciens[ligne.blocRaw] { data.bloc = bloc }
                    return data
                },
                mouvements: try context.fetch(FetchDescriptor<ProjetMouvementEpargne>()).map(\.data),
                parametres: reglages.parametres
            )
            return ProjetApercu(
                disponible: simulation.projection.disponibleHorizon,
                horizon: reglages.parametres.horizon,
                aFaire: try context.fetchCount(FetchDescriptor<ProjetTache>(predicate: #Predicate<ProjetTache> { !$0.faite }))
            )
        } catch {
            AppLogger.data.error("ProjetApercu: lecture impossible — \(error.localizedDescription)")
            return nil
        }
    }
}

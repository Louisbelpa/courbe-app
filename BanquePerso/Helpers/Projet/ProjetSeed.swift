import Foundation
import SwiftData

/// Chiffres d'exemple du module « Projet immo & épargne », insérés à la première ouverture.
/// Tout est inventé : ce code est copié dans un dépôt public. Les vrais chiffres viennent de la saisie ou d'une sauvegarde.
enum ProjetSeed {
    static let version = 2
    /// `ProjetReglages.seedVersion` tant que les chiffres d'exemple n'ont pas été modifiés : un import les remplace.
    static let exemple = -1

    // MARK: - Budget

    typealias Ligne = (bloc: ProjetBloc, sens: ProjetSens, poste: String, montant: Double)

    static func lignesBudget(_ scenario: ProjetScenario) -> [Ligne] {
        let avecEnfant = scenario == .avecEnfant
        var commun: [Ligne] = [
            (.commun, .sortie, "Mensualité de prêt", 1_500),
            (.commun, .sortie, "Charges de copro", 150),
            (.commun, .sortie, "Électricité", 90),
            (.commun, .sortie, "Internet", 30),
            (.commun, .sortie, "Loisirs", 125),
            (.commun, .sortie, "Taxe foncière", 80),
            (.commun, .sortie, "Alimentation", 500),
            (.commun, .sortie, "Assurance habitation", 25),
        ]
        if avecEnfant {
            commun.append((.commun, .sortie, "Enfant", 600))
        }
        return commun + [
            (.personne1, .entree, "Salaire", 2_600),
            (.personne1, .sortie, "Téléphone", 20),
            (.personne1, .sortie, "Épargne", avecEnfant ? 200 : 400),
            (.personne1, .sortie, "Transports", 80),
            (.personne2, .entree, "Salaire", 2_400),
            (.personne2, .sortie, "Téléphone", 15),
            (.personne2, .sortie, "Épargne", avecEnfant ? 150 : 300),
        ]
    }

    static func lignesBudgetData() -> [ProjetLigneBudgetData] {
        ProjetScenario.allCases.flatMap { s in
            lignesBudget(s).map { ProjetLigneBudgetData(scenario: s, bloc: $0.bloc, sens: $0.sens, poste: $0.poste, montant: $0.montant) }
        }
    }

    // MARK: - Mouvements d'épargne

    static func mouvements() -> [ProjetMouvementData] {
        func m(_ y: Int, _ mo: Int, _ compte: String, _ montant: Double, _ libelle: String) -> ProjetMouvementData {
            ProjetMouvementData(mois: YearMonth(y, mo), compte: compte, montant: montant, libelle: libelle)
        }
        return [
            m(2026, 12, "Livret A", 8_000, "Solde actuel"),
            m(2026, 12, "PEE", 20_000, "Solde actuel"),
            m(2026, 12, "PER épargne salariale", 5_000, "Solde actuel"),
            m(2026, 12, "PEA", 2_000, "Solde actuel"),
            m(2028, 9, "PER épargne salariale", -5_000, "Déblocage pour l'achat (apport)"),
            m(2028, 9, "PEE", -15_000, "Déblocage pour l'achat (apport)"),
            m(2027, 3, "PEE", 2_000, "Participation"),
        ] + (2028...2032).map { m($0, 3, "PEE", 2_000, "Participation (hypothèse)") }
    }

    // MARK: - Checklist

    static let taches: [(periode: String, textes: [String])] = [
        ("Janvier – mars 2028", ["Comparer les offres de prêt", "Reporter l'offre retenue dans l'onglet Crédit"]),
        ("Avril 2028", ["Demander le déblocage de l'épargne salariale", "Préparer les justificatifs"]),
        ("Septembre 2028", ["Signer chez le notaire"]),
        ("Fin 2028", ["Mettre à jour les vrais soldes"]),
        ("Si un enfant arrive", ["Passer en « Avec enfant »"]),
    ]

    // MARK: - Insertion

    /// Insère les chiffres d'exemple si le module n'a jamais été ouvert pour ce profil.
    /// - Returns: les réglages (existants ou créés).
    @MainActor
    @discardableResult
    static func seedIfNeeded(context: ModelContext) -> ProjetReglages {
        if let existant = (try? context.fetch(FetchDescriptor<ProjetReglages>()))?.first {
            convertirAnciensBlocs(context: context, parametres: existant.parametres)
            return existant
        }
        let reglages = ProjetReglages(seedVersion: exemple)
        context.insert(reglages)

        for scenario in ProjetScenario.allCases {
            for (i, l) in lignesBudget(scenario).enumerated() {
                context.insert(ProjetLigneBudget(
                    scenario: scenario, bloc: l.bloc, sens: l.sens, poste: l.poste, montant: l.montant, ordre: i
                ))
            }
        }
        for mv in mouvements() {
            context.insert(ProjetMouvementEpargne(mois: mv.mois, compte: mv.compte, montant: mv.montant, libelle: mv.libelle))
        }
        var ordre = 0
        for groupe in taches {
            for texte in groupe.textes {
                context.insert(ProjetTache(periode: groupe.periode, texte: texte, ordre: ordre))
                ordre += 1
            }
        }
        context.safeSave(origin: "ProjetSeed.seedIfNeeded")
        return reglages
    }

    /// Données du module d'origine, ouvertes par cette version sans passer par une sauvegarde.
    @MainActor
    private static func convertirAnciensBlocs(context: ModelContext, parametres: ProjetParametres) {
        let lignes = (try? context.fetch(FetchDescriptor<ProjetLigneBudget>(sortBy: [SortDescriptor(\.ordre)]))) ?? []
        let blocs = ProjetBloc.correspondance(blocs: lignes.map(\.blocRaw), parametres: parametres)
        guard !blocs.isEmpty else { return }
        for ligne in lignes {
            if let bloc = blocs[ligne.blocRaw] { ligne.bloc = bloc }
        }
        context.safeSave(origin: "ProjetSeed.convertirAnciensBlocs")
    }
}

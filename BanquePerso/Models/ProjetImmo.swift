import Foundation
import SwiftData

// MARK: - Module « Projet immo & épargne » — modèles persistés
//
// Toutes les propriétés ont une valeur par défaut (migration lightweight SwiftData).
// Les énumérations sont stockées en `String` brut ; les calculs travaillent sur des
// copies valeur (`ProjetLigneBudgetData`, `ProjetMouvementData`, `ProjetParametres`)
// définies dans `Helpers/Projet/ProjetCalculs.swift`.

/// Ligne de budget mensuel (€/mois), propre à un scénario.
@Model
final class ProjetLigneBudget {
    var id: UUID = UUID()
    var scenarioRaw: String = ProjetScenario.sansEnfant.rawValue
    var blocRaw: String = ProjetBloc.commun.rawValue
    var sensRaw: String = ProjetSens.sortie.rawValue
    var poste: String = ""
    var montant: Double = 0
    /// Ordre d'affichage dans la carte du bloc.
    var ordre: Int = 0

    init(
        id: UUID = UUID(),
        scenario: ProjetScenario,
        bloc: ProjetBloc,
        sens: ProjetSens,
        poste: String,
        montant: Double,
        ordre: Int = 0
    ) {
        self.id = id
        self.scenarioRaw = scenario.rawValue
        self.blocRaw = bloc.rawValue
        self.sensRaw = sens.rawValue
        self.poste = poste
        self.montant = montant
        self.ordre = ordre
    }

    var scenario: ProjetScenario {
        get { ProjetScenario(rawValue: scenarioRaw) ?? .sansEnfant }
        set { scenarioRaw = newValue.rawValue }
    }

    var bloc: ProjetBloc {
        get { ProjetBloc(rawValue: blocRaw) ?? .commun }
        set { blocRaw = newValue.rawValue }
    }

    var sens: ProjetSens {
        get { ProjetSens(rawValue: sensRaw) ?? .sortie }
        set { sensRaw = newValue.rawValue }
    }

    var data: ProjetLigneBudgetData {
        ProjetLigneBudgetData(scenario: scenario, bloc: bloc, sens: sens, poste: poste, montant: montant)
    }
}

/// Solde de départ ou mouvement prévu sur un compte d'épargne (montant négatif = sortie).
@Model
final class ProjetMouvementEpargne {
    var id: UUID = UUID()
    /// Mois au format `AAAAMM` (ex. 202703).
    var moisCode: Int = 202612
    var compte: String = ""
    var montant: Double = 0
    var libelle: String = ""

    init(id: UUID = UUID(), mois: YearMonth, compte: String, montant: Double, libelle: String) {
        self.id = id
        self.moisCode = mois.code
        self.compte = compte
        self.montant = montant
        self.libelle = libelle
    }

    var mois: YearMonth {
        get { YearMonth(code: moisCode) }
        set { moisCode = newValue.code }
    }

    var data: ProjetMouvementData {
        ProjetMouvementData(mois: mois, compte: compte, montant: montant, libelle: libelle)
    }
}

/// Réglages du module (une seule instance par profil).
/// Les paramètres sont stockés en JSON tolérant (clés absentes → valeurs par défaut),
/// pour pouvoir en ajouter sans migration SwiftData.
@Model
final class ProjetReglages {
    var id: UUID = UUID()
    var parametresData: Data = Data()
    /// Version des données de départ insérées (0 = jamais initialisé).
    var seedVersion: Int = 0

    init(id: UUID = UUID(), parametres: ProjetParametres = ProjetParametres(), seedVersion: Int = 0) {
        self.id = id
        self.parametresData = (try? JSONEncoder().encode(parametres)) ?? Data()
        self.seedVersion = seedVersion
    }

    var parametres: ProjetParametres {
        get {
            guard !parametresData.isEmpty,
                  let p = try? JSONDecoder().decode(ProjetParametres.self, from: parametresData)
            else { return ProjetParametres() }
            return p
        }
        set {
            do {
                parametresData = try JSONEncoder().encode(newValue)
            } catch {
                AppLogger.data.error("ProjetReglages: encodage des paramètres impossible — \(error.localizedDescription)")
            }
        }
    }
}

/// Tâche de la checklist « À faire ».
@Model
final class ProjetTache {
    var id: UUID = UUID()
    var periode: String = ""
    var texte: String = ""
    var faite: Bool = false
    var ordre: Int = 0

    init(id: UUID = UUID(), periode: String, texte: String, faite: Bool = false, ordre: Int = 0) {
        self.id = id
        self.periode = periode
        self.texte = texte
        self.faite = faite
        self.ordre = ordre
    }
}

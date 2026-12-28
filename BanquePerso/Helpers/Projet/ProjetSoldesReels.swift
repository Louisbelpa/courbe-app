import Foundation

/// Rapprochement entre les comptes synchronisés (Enable Banking, Finary) et les comptes
/// d'épargne du module Projet, pour remplacer les soldes de départ saisis à la main.
enum ProjetSoldesReels {

    struct Source: Hashable {
        var nom: String
        var solde: Double
        /// « Banque » (Enable Banking / saisie) ou « Finary ».
        var origine: String
    }

    struct Proposition: Identifiable, Hashable {
        /// Compte du module (« Livret A », « LDDS », « PEA »).
        var compte: String
        var source: Source
        /// Somme des soldes de départ actuellement saisis pour ce compte (premier mois projeté).
        var soldeDepart: Double

        var id: String { compte }
        var soldeReel: Double { source.solde }
        var ecart: Double { soldeReel - soldeDepart }
    }

    /// Comptes du module que l'on sait rapprocher.
    static let comptesCibles = [ProjetComptes.livretA, "LDDS", ProjetComptes.pea]

    /// Compte du module correspondant au nom d'un compte bancaire, ou nil.
    static func compteCible(pour nom: String) -> String? {
        let n = ProjetTexte.normaliser(nom)
        let mots = ProjetTexte.mots(nom)
        if mots.contains("ldds") || mots.contains("ldd") || n.contains("developpement durable") {
            return "LDDS"
        }
        let paires = zip(mots, mots.dropFirst())
        if paires.contains(where: { $0 == "livret" && $1 == "a" }) || n.contains("livret bleu") {
            return ProjetComptes.livretA
        }
        if mots.contains("pea") && !mots.contains("pme") {
            return ProjetComptes.pea
        }
        return nil
    }

    static func propositions(sources: [Source], mouvements: [ProjetMouvementData]) -> [Proposition] {
        let debut = mouvements.map(\.mois).min()
        return comptesCibles.compactMap { cible in
            // Plus gros solde correspondant (en cas de doublon banque / Finary).
            guard let source = sources
                .filter({ compteCible(pour: $0.nom) == cible })
                .max(by: { $0.solde < $1.solde })
            else { return nil }
            let cle = ProjetComptes.cle(cible)
            let depart = mouvements
                .filter { $0.mois == debut && ProjetComptes.cle($0.compte) == cle && $0.montant > 0 }
                .reduce(0) { $0 + $1.montant }
            return Proposition(compte: cible, source: source, soldeDepart: depart)
        }
    }
}

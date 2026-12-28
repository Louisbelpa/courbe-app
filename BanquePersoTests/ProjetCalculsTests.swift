import XCTest
import SwiftData
@testable import BanquePerso

/// Tests des règles de calcul du module « Projet immo & épargne » .
final class ProjetCalculsTests: XCTestCase {

    private let lignes = ProjetSeed.lignesBudgetData()
    private let mouvements = ProjetSeed.mouvements()

    /// Paramètres de référence : sans enfant, prudent, sans hausse de salaire.
    private func parametresReference() -> ProjetParametres {
        var p = ProjetParametres()
        p.scenario = .sansEnfant
        p.rendement = .prudent
        p.hausseSalairePct = 0
        return p
    }

    /// Prudent avec Livret A à 0 % (cas de vérification demandé).
    private let tauxReference = ProjetTaux(livrets: 0, autres: 0)

    private func projectionReference() -> ProjetProjection {
        let p = parametresReference()
        let b = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: p.scenario, partage: p.partage)
        return ProjetProjectionCalcul.projeter(
            mouvements: mouvements, parametres: p,
            epargneBase: b.epargnePersonne1, salaire: b.salairePersonne1, taux: tauxReference
        )
    }

    // MARK: - YearMonth

    func testYearMonthArithmetique() {
        let m = YearMonth(2027, 3)
        XCTAssertEqual(m.code, 202703)
        XCTAssertEqual(YearMonth(code: 202703), m)
        XCTAssertEqual(m.adding(months: 10), YearMonth(2028, 1))
        XCTAssertEqual(m.adding(months: -3), YearMonth(2026, 12))
        XCTAssertEqual(YearMonth(2032, 3).months(since: YearMonth(2027, 3)), 60)
        XCTAssertEqual(YearMonth(2027, 13), YearMonth(2028, 1))
        XCTAssertEqual(m.libelle, "mars 2027")
    }

    func testParametresDecodageTolerant() throws {
        let json = #"{"plafondLivretA": 30000, "horizon": 202912}"#.data(using: .utf8)!
        let p = try JSONDecoder().decode(ProjetParametres.self, from: json)
        XCTAssertEqual(p.plafondLivretA, 30_000)
        XCTAssertEqual(p.horizon, YearMonth(2029, 12))
        XCTAssertEqual(p.creditCapital, 260_000)
        XCTAssertEqual(p.nomPersonne1, "Alex")
        let rt = try JSONDecoder().decode(ProjetParametres.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(rt, p)
    }

    // MARK: - Budget

    func testBudgetSansEnfant() {
        let b = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: .sansEnfant, partage: .egal)
        XCTAssertEqual(b.commun, 2_500, accuracy: 0.001)
        XCTAssertEqual(b.pret, 1_500, accuracy: 0.001)
        XCTAssertEqual(b.entreesPersonne1, 2_600, accuracy: 0.001)
        XCTAssertEqual(b.entreesPersonne2, 2_400, accuracy: 0.001)
        XCTAssertEqual(b.revenus, 5_000, accuracy: 0.001)
        XCTAssertEqual(b.epargnePersonne1, 400)
        XCTAssertEqual(b.epargnePersonne2, 300)
        XCTAssertEqual(b.salairePersonne1, 2_600)
        XCTAssertEqual(b.versementCommun(.personne1), 1_250, accuracy: 0.001)
        XCTAssertEqual(b.versementCommun(.personne2), 1_250, accuracy: 0.001)
        XCTAssertEqual(b.partPret, 0.3, accuracy: 0.000_01)
    }

    func testResteAVivreReference() {
        let b = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: .sansEnfant, partage: .egal)
        XCTAssertEqual(b.resteAVivre(.personne1), 850, accuracy: 0.001)
        XCTAssertEqual(b.resteAVivre(.personne2), 835, accuracy: 0.001)
    }

    func testPartageProrata() {
        let b = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: .sansEnfant, partage: .prorata)
        XCTAssertEqual(b.quotePersonne1, 0.52, accuracy: 0.000_001)
        XCTAssertEqual(b.versementCommun(.personne1), 1_300, accuracy: 0.001)
        XCTAssertEqual(b.versementCommun(.personne1) + b.versementCommun(.personne2), b.commun, accuracy: 0.001)
    }

    func testBudgetAvecEnfant() {
        let b = ProjetBudgetCalcul.calculer(lignes: lignes, scenario: .avecEnfant, partage: .egal)
        XCTAssertEqual(b.commun, 3_100, accuracy: 0.001)
        XCTAssertEqual(b.epargnePersonne1, 200)
        XCTAssertEqual(b.epargnePersonne2, 150)
    }

    func testDetectionPostesSansAccentsNiCasse() {
        XCTAssertTrue(ProjetBudgetCalcul.estPret("MENSUALITÉ crédit"))
        XCTAssertTrue(ProjetBudgetCalcul.estPret("Prêt immo"))
        XCTAssertTrue(ProjetBudgetCalcul.estEpargne("epargne précaution"))
        XCTAssertFalse(ProjetBudgetCalcul.estPret("Électricité"))
    }

    // MARK: - Projection

    func testVersementsJusquAuPlafondDuLivretA() {
        let proj = projectionReference()
        // 8 000 + 400 par mois à partir de janvier 2027 : le plafond (22 950) est atteint au 38e versement.
        XCTAssertEqual(proj.etat(au: YearMonth(2027, 4))?.solde("Livret A") ?? 0, 9_600, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2030, 1))?.solde("Livret A") ?? 0, 22_800, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2030, 2))?.solde("Livret A") ?? 0, 22_950, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2031, 6))?.solde("Livret A") ?? 0, 22_950, accuracy: 0.01)
        XCTAssertEqual(proj.moments.first { $0.genre == .plafondLivretA }?.mois, YearMonth(2030, 2))
    }

    func testSurplusSurPEAApresPlafond() throws {
        let mars = try XCTUnwrap(projectionReference().etat(au: YearMonth(2030, 3)))
        XCTAssertEqual(mars.versementLivretA, 0)
        XCTAssertEqual(mars.versementPEA, 400)
        // PEA : 2 000 + 250 (reste de février) + 400 (mars)
        XCTAssertEqual(mars.solde("PEA"), 2_650, accuracy: 0.01)
    }

    func testPEEFifoEtLiberation() {
        let proj = projectionReference()
        // Septembre 2028 : 20 000 − 15 000 + 2 × 2 000 = 9 000, dont 5 000 datés de janvier 2026, libérés en janvier 2031.
        XCTAssertEqual(proj.etat(au: YearMonth(2028, 9))?.solde(ProjetComptes.peeBloque) ?? 0, 9_000, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2030, 12))?.solde(ProjetComptes.peeLibere) ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2031, 1))?.solde(ProjetComptes.peeLibere) ?? 0, 5_000, accuracy: 0.01)
        // Mars 2032 : les 2 000 de mars 2027 se libèrent ; restent 5 versements de 2 000.
        XCTAssertEqual(proj.fin?.solde(ProjetComptes.peeLibere) ?? 0, 7_000, accuracy: 0.01)
        XCTAssertEqual(proj.fin?.solde(ProjetComptes.peeBloque) ?? 0, 10_000, accuracy: 0.01)
    }

    func testLiberationPEEA5Ans() {
        var p = parametresReference()
        p.peeDateInitiale = YearMonth(2026, 3)
        p.horizon = YearMonth(2032, 12)
        let mvts = [
            ProjetMouvementData(mois: YearMonth(2026, 12), compte: "PEE", montant: 10_000, libelle: "Solde PEE"),
            ProjetMouvementData(mois: YearMonth(2027, 3), compte: "PEE", montant: 5_000, libelle: "Participation"),
            ProjetMouvementData(mois: YearMonth(2027, 4), compte: "PEE", montant: -12_000, libelle: "Retrait"),
        ]
        let proj = ProjetProjectionCalcul.projeter(mouvements: mvts, parametres: p, epargneBase: 0, salaire: 0, taux: tauxReference)
        // FIFO : la tranche initiale (datée mars 2026) est vidée, il reste 3 000 de la tranche de mars 2027.
        XCTAssertEqual(proj.etat(au: YearMonth(2027, 4))?.solde(ProjetComptes.peeBloque) ?? 0, 3_000, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2032, 2))?.solde(ProjetComptes.peeLibere) ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2032, 3))?.solde(ProjetComptes.peeLibere) ?? 0, 3_000, accuracy: 0.01)
        XCTAssertTrue(proj.moments.contains { $0.mois == YearMonth(2032, 3) && $0.genre == .liberationPEE(montant: 3_000) })
    }

    func testSoldeInitialPEEDateDePeeDateInitiale() {
        var p = parametresReference()
        p.peeDateInitiale = YearMonth(2026, 3)
        let mvts = [ProjetMouvementData(mois: YearMonth(2026, 12), compte: "PEE", montant: 1_000, libelle: "Solde")]
        let proj = ProjetProjectionCalcul.projeter(mouvements: mvts, parametres: p, epargneBase: 0, salaire: 0, taux: tauxReference)
        XCTAssertEqual(proj.etat(au: YearMonth(2031, 2))?.solde(ProjetComptes.peeBloque) ?? 0, 1_000, accuracy: 0.01)
        XCTAssertEqual(proj.etat(au: YearMonth(2031, 3))?.solde(ProjetComptes.peeLibere) ?? 0, 1_000, accuracy: 0.01)
    }

    func testRendementMensuelSaufPremierMois() {
        var p = parametresReference()
        p.epargneDebut = YearMonth(2040, 1)
        p.horizon = YearMonth(2027, 12)
        let mvts = [ProjetMouvementData(mois: YearMonth(2026, 12), compte: "Livret A", montant: 10_000, libelle: "Solde")]
        let proj = ProjetProjectionCalcul.projeter(
            mouvements: mvts, parametres: p, epargneBase: 0, salaire: 0,
            taux: ProjetTaux(livrets: 0.015, autres: 0)
        )
        XCTAssertEqual(proj.debut?.solde("Livret A") ?? 0, 10_000, accuracy: 0.001)
        // 12 mois de capitalisation au taux mensuel équivalent = +1,5 % sur l'année.
        XCTAssertEqual(proj.fin?.solde("Livret A") ?? 0, 10_150, accuracy: 0.01)
    }

    func testInteretsPeuventDepasserLePlafond() {
        var p = parametresReference()
        p.horizon = YearMonth(2027, 12)
        let mvts = [ProjetMouvementData(mois: YearMonth(2026, 12), compte: "Livret A", montant: 22_950, libelle: "Solde")]
        let proj = ProjetProjectionCalcul.projeter(
            mouvements: mvts, parametres: p, epargneBase: 100, salaire: 0,
            taux: ProjetTaux(livrets: 0.03, autres: 0)
        )
        XCTAssertGreaterThan(proj.fin?.solde("Livret A") ?? 0, 22_950)
        XCTAssertEqual(proj.fin?.solde("PEA") ?? 0, 1_200, accuracy: 0.01)
    }

    func testHausseSalaireAnnuelle() {
        var p = parametresReference()
        p.hausseSalairePct = 1.5
        p.partHausseEpargneePct = 50
        XCTAssertEqual(ProjetProjectionCalcul.epargneMensuelle(annee: 2027, base: 400, salaire: 2_600, parametres: p), 400, accuracy: 0.001)
        let attendu2029 = 400 + 2_600 * (pow(1.015, 2) - 1) * 0.5
        XCTAssertEqual(ProjetProjectionCalcul.epargneMensuelle(annee: 2029, base: 400, salaire: 2_600, parametres: p), attendu2029, accuracy: 0.001)
    }

    func testStatutDesComptes() {
        XCTAssertTrue(ProjetComptes.estBloque("PEE bloqué"))
        XCTAssertTrue(ProjetComptes.estBloque("PER épargne salariale"))
        XCTAssertTrue(ProjetComptes.estBloque("PER versements volontaires"))
        XCTAssertFalse(ProjetComptes.estBloque("PEE libéré"))
        XCTAssertFalse(ProjetComptes.estBloque("Livret A"))
        XCTAssertFalse(ProjetComptes.estBloque("PEA"))
        XCTAssertFalse(ProjetComptes.estBloque("LDDS"))
        XCTAssertTrue(ProjetComptes.estLivret("LDDS"))
        XCTAssertFalse(ProjetComptes.estLivret("PEA"))
    }

    func testResumeEtApport() {
        let proj = projectionReference()
        XCTAssertEqual(proj.apportDebloque, 20_000, accuracy: 0.01)
        // Début (décembre 2026) : disponible = Livret A + PEA.
        XCTAssertEqual(proj.disponibleDebut, 8_000 + 2_000, accuracy: 0.01)
        XCTAssertEqual(proj.totalDebut, 8_000 + 20_000 + 5_000 + 2_000, accuracy: 0.01)
        XCTAssertEqual(proj.fin?.mois, YearMonth(2032, 12))
        XCTAssertEqual(proj.disponibleHorizon + proj.bloqueHorizon, proj.totalHorizon, accuracy: 0.01)
        XCTAssertEqual(proj.disponibleDecembres.map(\.annee), [2026, 2027, 2028, 2029, 2030, 2031, 2032])
    }

    func testMomentsChronologiques() {
        let proj = projectionReference()
        let mois = proj.moments.map(\.mois)
        XCTAssertEqual(mois, mois.sorted())
        XCTAssertTrue(proj.moments.contains { $0.mois == YearMonth(2027, 3) && $0.genre == .mouvements })
    }

    // MARK: - Crédit

    func testCreditMensualiteEtCouts() {
        let r = ProjetCreditCalcul.calculer(capital: 260_000, dureeAns: 25, tauxPct: 3.5, assurancePct: 0.30)
        let i = 0.035 / 12
        let m = 260_000 * i / (1 - pow(1 + i, -300))
        XCTAssertEqual(r.mensualiteHorsAssurance, m, accuracy: 0.001)
        XCTAssertEqual(r.assuranceMensuelle, 65, accuracy: 0.001)
        XCTAssertEqual(r.coutInterets, m * 300 - 260_000, accuracy: 0.01)
        XCTAssertEqual(r.coutAssurance, 65 * 300, accuracy: 0.01)
        XCTAssertEqual(r.capitalRestantParAnnee.count, 25)
        XCTAssertEqual(r.capitalRestantParAnnee.last ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(r.mensualiteTotale.rounded(), (m + 65).rounded())
    }

    func testCapitalRestantDu() {
        let crd0 = ProjetCreditCalcul.capitalRestantDu(capital: 100_000, tauxAnnuelPct: 3, dureeMois: 120, apres: 0)
        XCTAssertEqual(crd0, 100_000, accuracy: 0.001)
        let crd1 = ProjetCreditCalcul.capitalRestantDu(capital: 100_000, tauxAnnuelPct: 3, dureeMois: 120, apres: 1)
        let m = ProjetCreditCalcul.mensualite(capital: 100_000, tauxAnnuelPct: 3, dureeMois: 120)
        XCTAssertEqual(crd1, 100_000 * 1.0025 - m, accuracy: 0.001)
        XCTAssertEqual(ProjetCreditCalcul.mensualite(capital: 1_200, tauxAnnuelPct: 0, dureeMois: 12), 100)
    }

    // MARK: - Patrimoine

    func testPatrimoineNet() {
        let p = parametresReference()
        let proj = projectionReference()
        let points = ProjetPatrimoineCalcul.calculer(projection: proj, parametres: p, rendement: .prudent)
        XCTAssertEqual(points.first?.mois, YearMonth(2028, 9))
        // Au début du crédit : 50 % × (300 000 − 260 000).
        XCTAssertEqual(points.first?.appartNet ?? 0, 20_000, accuracy: 0.01)
        XCTAssertEqual(points.first?.epargne ?? 0, proj.etat(au: YearMonth(2028, 9))?.total ?? -1, accuracy: 0.01)
        let pModere = ProjetPatrimoineCalcul.calculer(projection: proj, parametres: p, rendement: .modere)
        let unAn = pModere.first { $0.mois == YearMonth(2029, 9) }!
        XCTAssertEqual(unAn.valeurAppart, 300_000 * 1.01, accuracy: 0.01)
    }

    // MARK: - Locatif

    func testSimulateurLocatif() {
        let p = ProjetParametres()
        let r = ProjetLocatifCalcul.calculer(p, pretActuel: 1_500, revenusFoyer: 5_000)
        XCTAssertEqual(r.coutAcquisition, 162_000, accuracy: 0.01)
        XCTAssertEqual(r.emprunt, 132_000, accuracy: 0.01)
        let m = ProjetCreditCalcul.mensualite(capital: 132_000, tauxAnnuelPct: 3.5, dureeMois: 240)
        XCTAssertEqual(r.mensualite, m, accuracy: 0.001)
        XCTAssertEqual(r.assuranceMensuelle, 33, accuracy: 0.001)
        XCTAssertEqual(r.cashflow, 750 - m - 33 - 150, accuracy: 0.001)
        XCTAssertEqual(r.rendementBrut, 9_000 / 162_000, accuracy: 0.000_01)
        XCTAssertEqual(r.endettement, (1_500 + m + 33) / (5_000 + 525), accuracy: 0.000_01)
        XCTAssertFalse(r.endettementOK)
    }

    // MARK: - Seed & sauvegarde

    /// Sauvegarde de l'app d'origine : les blocs portent les prénoms.
    private func ancienneSauvegarde(noms: (String, String) = ("Alex", "Camille")) throws -> BackupService.ProjetBackup {
        let json = """
        {"seedVersion": 1,
         "parametres": {"nomPersonne1": "\(noms.0)", "nomPersonne2": "\(noms.1)", "plafondLivretA": 12345, "prixAppart": 222000,
                        "scenario": "avecEnfant", "horizon": 202912},
         "lignes": [
          {"id": "11111111-1111-1111-1111-111111111111", "scenario": "avecEnfant", "bloc": "camille", "sens": "entree", "poste": "Salaire", "montant": 2100.5, "ordre": 5},
          {"id": "22222222-2222-2222-2222-222222222222", "scenario": "avecEnfant", "bloc": "commun", "sens": "sortie", "poste": "Prêt", "montant": 900, "ordre": 0},
          {"id": "33333333-3333-3333-3333-333333333333", "scenario": "avecEnfant", "bloc": "alex", "sens": "entree", "poste": "Salaire", "montant": 1900, "ordre": 3}],
         "mouvements": [{"id": "44444444-4444-4444-4444-444444444444", "moisCode": 202703, "compte": "PEE", "montant": -1500, "libelle": "Achat"}],
         "taches": [
          {"id": "55555555-5555-5555-5555-555555555555", "periode": "Mars 2027", "texte": "Signer", "faite": true, "ordre": 0},
          {"id": "66666666-6666-6666-6666-666666666666", "periode": "Mai 2027", "texte": "Ranger", "faite": false, "ordre": 1}]}
        """
        return try JSONDecoder().decode(BackupService.ProjetBackup.self, from: Data(json.utf8))
    }

    @MainActor
    func testExempleInsereUneFoisEtNonSauvegarde() throws {
        let conteneur = try makeEmptyContainer()
        let ctx = conteneur.mainContext
        ProjetSeed.seedIfNeeded(context: ctx)
        ProjetSeed.seedIfNeeded(context: ctx)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ProjetReglages>()), 1)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ProjetLigneBudget>()), lignes.count)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<ProjetMouvementEpargne>()), mouvements.count)
        XCTAssertNil(try BackupService.backupData(from: ctx).projet)
        XCTAssertNil(ProjetApercu.charger(context: ctx))
    }

    @MainActor
    func testImportRemplaceLExempleEtGardeTout() throws {
        let source = try makeEmptyContainer()
        ProjetSeed.seedIfNeeded(context: source.mainContext)
        XCTAssertTrue(BackupService.importProjet(try ancienneSauvegarde(), into: source.mainContext))
        source.mainContext.safeSave(origin: "test")

        // Aller-retour complet : export, JSON, import dans un autre profil.
        let data = try JSONEncoder().encode(try BackupService.backupData(from: source.mainContext))
        let cible = try makeEmptyContainer()
        let decoded = try JSONDecoder().decode(BackupService.BackupData.self, from: data)
        guard case .success(let resultat) = BackupService.importBackupData(backup: decoded, into: cible.mainContext) else {
            return XCTFail("Import refusé")
        }
        XCTAssertEqual(resultat.projetsImported, 1)

        for ctx in [source.mainContext, cible.mainContext] {
            let budget = try ctx.fetch(FetchDescriptor<ProjetLigneBudget>(sortBy: [SortDescriptor(\.ordre)]))
            XCTAssertEqual(budget.map(\.bloc), [.commun, .personne1, .personne2])
            XCTAssertEqual(budget.map(\.montant), [900, 1_900, 2_100.5])
            XCTAssertEqual(budget.map(\.scenario), [.avecEnfant, .avecEnfant, .avecEnfant])
            let mouvement = try XCTUnwrap(ctx.fetch(FetchDescriptor<ProjetMouvementEpargne>()).first)
            XCTAssertEqual(mouvement.data, ProjetMouvementData(mois: YearMonth(2027, 3), compte: "PEE", montant: -1_500, libelle: "Achat"))
            let taches = try ctx.fetch(FetchDescriptor<ProjetTache>(sortBy: [SortDescriptor(\.ordre)]))
            XCTAssertEqual(taches.map(\.faite), [true, false])
            let reglages = try ctx.fetch(FetchDescriptor<ProjetReglages>())
            XCTAssertEqual(reglages.count, 1)
            XCTAssertEqual(reglages.first?.parametres.plafondLivretA, 12_345)
            XCTAssertEqual(reglages.first?.parametres.nomPersonne2, "Camille")
            XCTAssertEqual(ProjetApercu.charger(context: ctx)?.aFaire, 1)
        }
        // Un module déjà personnel n'est jamais remplacé.
        XCTAssertFalse(BackupService.importProjet(try ancienneSauvegarde(), into: cible.mainContext))
    }

    @MainActor
    func testAnciennesDonneesOuvertesDirectement() throws {
        let conteneur = try makeEmptyContainer()
        let ctx = conteneur.mainContext
        var parametres = ProjetParametres()
        (parametres.nomPersonne1, parametres.nomPersonne2) = ("Alex", "Camille")
        ctx.insert(ProjetReglages(parametres: parametres, seedVersion: 1))
        for (ordre, bloc) in ["commun", "alex", "camille"].enumerated() {
            let ligne = ProjetLigneBudget(scenario: .sansEnfant, bloc: .commun, sens: .sortie, poste: "Test", montant: 1, ordre: ordre)
            ligne.blocRaw = bloc
            ctx.insert(ligne)
        }
        ctx.safeSave(origin: "test")
        ProjetSeed.seedIfNeeded(context: ctx)
        let blocs = try ctx.fetch(FetchDescriptor<ProjetLigneBudget>(sortBy: [SortDescriptor(\.ordre)])).map(\.blocRaw)
        XCTAssertEqual(blocs, ["commun", "personne1", "personne2"])
    }

    func testCorrespondanceDesAnciensBlocs() {
        var p = ProjetParametres()
        (p.nomPersonne1, p.nomPersonne2) = ("Élodie", "Sam")
        XCTAssertEqual(ProjetBloc.correspondance(blocs: ["commun", "sam", "elodie", "sam"], parametres: p), ["sam": .personne2, "elodie": .personne1])
        // Prénoms changés depuis : ordre d'affichage.
        XCTAssertEqual(ProjetBloc.correspondance(blocs: ["commun", "a", "b"], parametres: p), ["a": .personne1, "b": .personne2])
        // Un seul des deux changé.
        XCTAssertEqual(ProjetBloc.correspondance(blocs: ["a", "elodie"], parametres: p), ["a": .personne2, "elodie": .personne1])
        XCTAssertTrue(ProjetBloc.correspondance(blocs: ["commun", "personne1", "personne2"], parametres: p).isEmpty)
    }

    func testApercuDeSauvegardeAnnonceLeProjet() throws {
        let projet: [String: Any] = ["lignes": [1, 2, 3], "mouvements": [1, 2], "taches": [1]]
        let complet = try JSONSerialization.data(withJSONObject: [
            "profiles": [["name": "A"], ["name": "B"]],
            "profileStores": [["store": ["transactions": [1], "projet": projet]], ["store": ["transactions": [1]]]]
        ])
        let apercu = try XCTUnwrap(BackupService.previewBackup(data: complet))
        XCTAssertEqual(apercu.totalTransactions, 2)
        XCTAssertEqual(apercu.projet, "Projet immo : 3 lignes de budget, 2 mouvements, 1 tâches")
        let sans = try JSONSerialization.data(withJSONObject: ["transactions": [1]])
        XCTAssertNil(BackupService.previewBackup(data: sans)?.projet)
    }

    // MARK: - Soldes réels & rappels

    func testRapprochementComptesBancaires() {
        XCTAssertEqual(ProjetSoldesReels.compteCible(pour: "LIVRET A"), "Livret A")
        XCTAssertEqual(ProjetSoldesReels.compteCible(pour: "Livret A Camille"), "Livret A")
        XCTAssertEqual(ProjetSoldesReels.compteCible(pour: "Livret Développement Durable"), "LDDS")
        XCTAssertEqual(ProjetSoldesReels.compteCible(pour: "LDDS"), "LDDS")
        XCTAssertEqual(ProjetSoldesReels.compteCible(pour: "PEA Boursorama"), "PEA")
        XCTAssertNil(ProjetSoldesReels.compteCible(pour: "PEA-PME"))
        XCTAssertNil(ProjetSoldesReels.compteCible(pour: "Livret Avenir"))
        XCTAssertNil(ProjetSoldesReels.compteCible(pour: "Compte courant"))
    }

    func testPropositionsSoldesReels() {
        let sources = [
            ProjetSoldesReels.Source(nom: "Livret A", solde: 11_000, origine: "Banque"),
            ProjetSoldesReels.Source(nom: "PEA", solde: 2_800, origine: "Finary"),
            ProjetSoldesReels.Source(nom: "Compte chèques", solde: 1_500, origine: "Banque"),
        ]
        let props = ProjetSoldesReels.propositions(sources: sources, mouvements: mouvements)
        XCTAssertEqual(props.map(\.compte), ["Livret A", "PEA"])
        XCTAssertEqual(props.first?.soldeDepart, 8_000)
        XCTAssertEqual(props.first?.ecart ?? 0, 3_000, accuracy: 0.01)
    }

    func testDatesDesRappels() {
        for groupe in ProjetSeed.taches where groupe.periode != "Si un enfant arrive" {
            XCTAssertNotNil(ProjetNotifications.dateDebut(periode: groupe.periode), groupe.periode)
        }
        XCTAssertNil(ProjetNotifications.dateDebut(periode: "Si un enfant arrive"))
        XCTAssertEqual(ProjetNotifications.dateDebut(periode: "Mars 2027")?.month, 3)
        XCTAssertEqual(ProjetNotifications.dateDebut(periode: "Avril – juin 2027")?.month, 4)
        XCTAssertEqual(ProjetNotifications.dateDebut(periode: "Été 2027")?.month, 7)
        XCTAssertEqual(ProjetNotifications.dateDebut(periode: "Fin 2027")?.month, 11)
        XCTAssertEqual(ProjetNotifications.dateDebut(periode: "2028 et 2029")?.year, 2028)
    }

    func testComptesBloquesRegroupesALAffichage() {
        let comptes = ["Livret A", "PEE bloqué", "PEA", "PER versements volontaires", "PEE libéré"]
        XCTAssertEqual(ProjetComptes.affiches(comptes), ["Livret A", "PEA", "PEE libéré", ProjetComptes.groupeBloque])
        XCTAssertEqual(ProjetComptes.affiches(["Livret A"]), ["Livret A"])

        let mois = ProjetMoisProjection(mois: YearMonth(2027, 1), soldes: [
            "Livret A": 1_000, "PEE bloqué": 2_000, "PER versements volontaires": 500, "PER épargne salariale": 300,
        ])
        XCTAssertEqual(mois.soldeAffiche(ProjetComptes.groupeBloque), 2_800, accuracy: 0.01)
        XCTAssertEqual(mois.soldeAffiche("Livret A"), 1_000, accuracy: 0.01)
    }
}

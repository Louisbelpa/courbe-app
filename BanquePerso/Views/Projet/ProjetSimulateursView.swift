import SwiftUI
import Charts

// MARK: - Crédit

struct ProjetCreditView: View {
    @Bindable var vm: ProjetViewModel
    /// Brouillon initialisé dès la création de la vue (pas de saut au premier rendu).
    @State private var brouillon: ProjetParametres
    @State private var selection: Int?

    init(vm: ProjetViewModel) {
        self.vm = vm
        _brouillon = State(initialValue: vm.parametres)
    }

    private var modifie: Bool {
        brouillon.creditCapital != vm.parametres.creditCapital
            || brouillon.creditDureeAns != vm.parametres.creditDureeAns
            || brouillon.creditTauxPct != vm.parametres.creditTauxPct
            || brouillon.creditAssurancePct != vm.parametres.creditAssurancePct
    }

    var body: some View {
        let r = ProjetCreditCalcul.calculer(brouillon)
        let b = vm.budget
        LazyVStack(spacing: AppSpacing.section) {
            resultat(r, budgetPret: b.pret)
            SimJaugeEndettement(
                titre: "Part des revenus",
                taux: r.partRevenus(b.revenus),
                explication: "Mensualité \(vm.eur(r.mensualiteTotale)) sur \(vm.eur(b.revenus)) de revenus (\(vm.parametres.scenario.libelle.lowercased()))."
            )
            parametres
            if !r.capitalRestantParAnnee.isEmpty {
                graphique(r)
            }
        }
        .onChange(of: vm.parametres) { ancien, nouveau in
            // Réglages remplacés ailleurs (réinitialisation…) : on suit si le brouillon n'était pas modifié.
            if !modifieCredit(brouillon, ancien) { brouillon = nouveau }
        }
    }

    private func modifieCredit(_ a: ProjetParametres, _ b: ProjetParametres) -> Bool {
        a.creditCapital != b.creditCapital || a.creditDureeAns != b.creditDureeAns
            || a.creditTauxPct != b.creditTauxPct || a.creditAssurancePct != b.creditAssurancePct
    }

    // MARK: Résultat

    private func resultat(_ r: ProjetCreditResultat, budgetPret: Double) -> some View {
        let ecart = r.ecart(avecBudget: budgetPret)
        let total = r.capital + r.coutTotal
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                SimLibelle("Mensualité")
                Text(vm.eur(r.mensualiteTotale))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text("dont \(vm.eur(r.assuranceMensuelle)) d'assurance · \(SimFormat.duree(mois: r.dureeMois))")
                    .font(.caption)
                    .foregroundStyle(AppDesign.bodyColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if budgetPret > 0 {
                HStack(spacing: 6) {
                    Image(systemName: ecart > 0.5 ? "arrow.up.right" : "checkmark")
                        .font(.caption.weight(.bold))
                    Text(ecart > 0.5
                         ? "\(vm.eur(ecart)) au-dessus du budget (\(vm.eur(budgetPret)) / mois)"
                         : "Dans le budget prévu (\(vm.eur(budgetPret)) / mois)")
                        .font(.caption.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(ecart > 0.5 ? AppDesign.brickRed : AppDesign.income)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background((ecart > 0.5 ? AppDesign.brickRed : AppDesign.income).opacity(0.12), in: Capsule())
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    SimLibelle("Total remboursé")
                    Spacer()
                    Text(vm.eur(total))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppDesign.titleColor)
                        .contentTransition(.numericText())
                }
                SimBarreRepartition(parts: [
                    .init(libelle: "Capital", valeur: r.capital, couleur: AppDesign.accent),
                    .init(libelle: "Intérêts", valeur: r.coutInterets, couleur: AppDesign.orange),
                    .init(libelle: "Assurance", valeur: r.coutAssurance, couleur: AppDesign.warmGold),
                ], eur: vm.eur)
                Text("Coût du crédit : \(vm.eur(r.coutTotal)) (intérêts + assurance)")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.easeShort, value: r)
    }

    // MARK: Paramètres

    private var parametres: some View {
        SimCarteParametres(
            titre: "Paramètres du prêt",
            modifie: modifie,
            enregistrer: enregistrer,
            annuler: { brouillon = vm.parametres }
        ) {
            ProjetChampMontant(titre: "Capital", valeur: $brouillon.creditCapital, decimales: 0)
            SimSeparateur()
            ProjetChampMontant(titre: "Durée", valeur: $brouillon.creditDureeAns, suffixe: "ans", decimales: 0)
            SimSeparateur()
            ProjetChampMontant(titre: "Taux", valeur: $brouillon.creditTauxPct, suffixe: "%", decimales: 3)
            SimSeparateur()
            ProjetChampMontant(titre: "Assurance", valeur: $brouillon.creditAssurancePct, suffixe: "%/an", decimales: 3)
        }
    }

    private func enregistrer() {
        var p = vm.parametres
        p.creditCapital = brouillon.creditCapital
        p.creditDureeAns = brouillon.creditDureeAns
        p.creditTauxPct = brouillon.creditTauxPct
        p.creditAssurancePct = brouillon.creditAssurancePct
        vm.parametres = p
        HapticService.transactionSaved()
    }

    // MARK: Graphique

    private func graphique(_ r: ProjetCreditResultat) -> some View {
        let donnees = [(annee: 0, crd: r.capital)]
            + r.capitalRestantParAnnee.enumerated().map { (annee: $0.offset + 1, crd: $0.element) }
        let choisi = selection.flatMap { s in donnees.first { $0.annee == min(max(s, 0), donnees.count - 1) } }
        let pas = donnees.count > 16 ? 5 : (donnees.count > 8 ? 2 : 1)
        return VStack(alignment: .leading, spacing: 12) {
            // En-tête à hauteur fixe : la valeur touchée s'affiche ici, sans bulle qui chevauche la courbe.
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capital restant dû")
                        .font(.headline)
                        .foregroundStyle(AppDesign.titleColor)
                    Text(choisi.map { $0.annee == 0 ? "Au départ" : "Fin de l'année \($0.annee)" } ?? "Touchez la courbe")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .contentTransition(.opacity)
                }
                Spacer()
                if let c = choisi {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(vm.eur(c.crd))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppDesign.titleColor)
                            .contentTransition(.numericText())
                        Text("\(ProjetFormat.pourcent(r.capital > 0 ? c.crd / r.capital : 0)) du capital")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                    .transition(.opacity)
                }
            }
            .frame(minHeight: 36, alignment: .top)
            .animation(AppMotion.listSegment, value: choisi?.annee)

            Chart {
                ForEach(donnees, id: \.annee) { d in
                    AreaMark(x: .value("Année", d.annee), y: .value("Capital", d.crd))
                        .foregroundStyle(
                            LinearGradient(colors: [AppDesign.accent.opacity(0.25), AppDesign.accent.opacity(0.02)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Année", d.annee), y: .value("Capital", d.crd))
                        .foregroundStyle(AppDesign.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.monotone)
                }
                if let c = choisi {
                    RuleMark(x: .value("Année", c.annee))
                        .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    PointMark(x: .value("Année", c.annee), y: .value("Capital", c.crd))
                        .foregroundStyle(AppDesign.accent)
                        .symbolSize(70)
                }
            }
            .chartXSelection(value: $selection)
            .chartXScale(domain: 0...max(1, donnees.count - 1))
            .chartXAxis {
                AxisMarks(values: .stride(by: Double(pas))) { v in
                    AxisGridLine().foregroundStyle(AppDesign.captionColor.opacity(0.15))
                    AxisValueLabel {
                        if let a = v.as(Int.self) { Text(a == 0 ? "0" : "\(a) a") }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine().foregroundStyle(AppDesign.captionColor.opacity(0.15))
                    AxisValueLabel {
                        if let d = v.as(Double.self) { Text(vm.masquer ? "•••" : d.compactChartCurrency) }
                    }
                }
            }
            .frame(height: 180)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Capital restant dû")
            .accessibilityValue("De \(vm.eur(r.capital)) au départ à zéro après \(SimFormat.duree(mois: r.dureeMois))")
        }
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}

// MARK: - Locatif

struct ProjetLocatifView: View {
    @Bindable var vm: ProjetViewModel
    @State private var brouillon: ProjetParametres
    @State private var pretOuvert = false

    init(vm: ProjetViewModel) {
        self.vm = vm
        _brouillon = State(initialValue: vm.parametres)
    }

    private func modifieLocatif(_ a: ProjetParametres, _ p: ProjetParametres) -> Bool {
        a.locPrix != p.locPrix || a.locNotairePct != p.locNotairePct
            || a.locApport != p.locApport || a.locTauxPct != p.locTauxPct
            || a.locDureeAns != p.locDureeAns || a.locAssurancePct != p.locAssurancePct
            || a.locLoyer != p.locLoyer || a.locCharges != p.locCharges
    }

    private var modifie: Bool { modifieLocatif(brouillon, vm.parametres) }

    var body: some View {
        let r = ProjetLocatifCalcul.calculer(brouillon, pretActuel: vm.budget.pret, revenusFoyer: vm.budget.revenus)
        LazyVStack(spacing: AppSpacing.section) {
            resultat(r)
            SimJaugeEndettement(
                titre: "Taux d'endettement",
                taux: r.endettement,
                explication: r.explicationEndettement,
                detailCalcul: "(prêt actuel \(vm.eur(vm.budget.pret)) + nouvelle mensualité assurance comprise) ÷ (revenus \(vm.eur(vm.budget.revenus)) + 70 % du loyer)."
            )
            parametres
            apport
        }
        .onChange(of: vm.parametres) { ancien, nouveau in
            if !modifieLocatif(brouillon, ancien) { brouillon = nouveau }
        }
    }

    // MARK: Résultat

    private func resultat(_ r: ProjetLocatifResultat) -> some View {
        let positif = r.cashflow >= 0
        let couleur = positif ? AppDesign.income : AppDesign.brickRed
        let credit = r.mensualite + r.assuranceMensuelle
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                SimLibelle("Cash-flow mensuel")
                Text((positif ? "+" : "−") + vm.eur(abs(r.cashflow)))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .foregroundStyle(couleur)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                Text(positif ? "Le loyer couvre le crédit et les charges (avant impôts)." : "Effort d'épargne mensuel à prévoir (avant impôts).")
                    .font(.caption)
                    .foregroundStyle(AppDesign.bodyColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Décomposition du cash-flow : lisible sans graphique.
            VStack(spacing: 8) {
                SimLigneMontant(libelle: "Loyer", valeur: "+" + vm.eur(brouillon.locLoyer))
                SimLigneMontant(libelle: "Crédit (dont \(vm.eur(r.assuranceMensuelle)) d'assurance)", valeur: "−" + vm.eur(credit))
                SimLigneMontant(libelle: "Charges", valeur: "−" + vm.eur(brouillon.locCharges))
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                SimStat(titre: "Emprunt", valeur: vm.eur(r.emprunt), detail: "sur \(vm.eur(r.coutAcquisition)) frais compris")
                SimStat(titre: "Rendement brut", valeur: ProjetFormat.pourcent(r.rendementBrut), detail: "loyer annuel / coût total")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.easeShort, value: r)
    }

    // MARK: Paramètres

    private var resumePret: String {
        "\(SimFormat.nombre(brouillon.locTauxPct, decimales: 2)) % · \(SimFormat.nombre(brouillon.locDureeAns, decimales: 0)) ans · assurance \(SimFormat.nombre(brouillon.locAssurancePct, decimales: 2)) %"
    }

    private var parametres: some View {
        SimCarteParametres(
            titre: "Le bien",
            modifie: modifie,
            enregistrer: enregistrer,
            annuler: { brouillon = vm.parametres }
        ) {
            ProjetChampMontant(titre: "Prix", valeur: $brouillon.locPrix, decimales: 0)
            SimSeparateur()
            ProjetChampMontant(titre: "Frais de notaire", valeur: $brouillon.locNotairePct, suffixe: "%", decimales: 1)
            SimSeparateur()
            ProjetChampMontant(titre: "Apport", valeur: $brouillon.locApport, decimales: 0)
            SimSeparateur()
            ProjetChampMontant(titre: "Loyer", valeur: $brouillon.locLoyer, suffixe: "€/mois", decimales: 0)
            SimSeparateur()
            ProjetChampMontant(titre: "Charges", valeur: $brouillon.locCharges, suffixe: "€/mois", decimales: 0)

            SimRepliable(titre: "Le prêt", resume: resumePret, ouvert: $pretOuvert) {
                VStack(spacing: 0) {
                    ProjetChampMontant(titre: "Taux", valeur: $brouillon.locTauxPct, suffixe: "%", decimales: 3)
                    SimSeparateur()
                    ProjetChampMontant(titre: "Durée", valeur: $brouillon.locDureeAns, suffixe: "ans", decimales: 0)
                    SimSeparateur()
                    ProjetChampMontant(titre: "Assurance", valeur: $brouillon.locAssurancePct, suffixe: "%/an", decimales: 3)
                }
            }
            .padding(.top, 14)
        }
    }

    private func enregistrer() {
        var p = vm.parametres
        p.locPrix = brouillon.locPrix
        p.locNotairePct = brouillon.locNotairePct
        p.locApport = brouillon.locApport
        p.locTauxPct = brouillon.locTauxPct
        p.locDureeAns = brouillon.locDureeAns
        p.locAssurancePct = brouillon.locAssurancePct
        p.locLoyer = brouillon.locLoyer
        p.locCharges = brouillon.locCharges
        vm.parametres = p
        HapticService.transactionSaved()
    }

    // MARK: Apport

    private var apport: some View {
        let annees = vm.projection.disponibleDecembres
        let premiere = annees.first { $0.disponible >= brouillon.locApport }?.annee
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Épargne disponible pour l'apport")
                    .font(.headline)
                    .foregroundStyle(AppDesign.titleColor)
                Text(premiere.map { "Apport de \(vm.eur(brouillon.locApport)) atteint en décembre \(String($0))" }
                     ?? "Apport de \(vm.eur(brouillon.locApport)) non atteint sur la projection")
                    .font(.caption)
                    .foregroundStyle(premiere == nil ? AppDesign.orange : AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(Array(annees.enumerated()), id: \.element.annee) { i, d in
                    if i > 0 { Divider() }
                    HStack {
                        Text("Décembre \(String(d.annee))")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.bodyColor)
                        Spacer()
                        if d.disponible >= brouillon.locApport {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(AppDesign.income)
                                .accessibilityLabel("Apport atteint")
                        }
                        Text(vm.eur(d.disponible))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(d.disponible >= brouillon.locApport ? AppDesign.income : AppDesign.titleColor)
                    }
                    .padding(.vertical, 8)
                }
            }
            Label("PEE et PER ne se débloquent pas pour un achat locatif : seule l'épargne disponible compte.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}

// MARK: - Composants privés

private enum SimFormat {
    static func duree(mois: Int) -> String {
        let a = mois / 12, m = mois % 12
        if m == 0 { return a <= 1 ? "\(a) an" : "\(a) ans" }
        return a == 0 ? "\(m) mois" : "\(a) ans \(m) mois"
    }

    static func nombre(_ v: Double, decimales: Int) -> String {
        v.formatted(.number.precision(.fractionLength(0...decimales)).locale(Locale(identifier: "fr_FR")))
    }
}

/// Libellé de métrique en petites capitales.
private struct SimLibelle: View {
    let texte: String
    init(_ texte: String) { self.texte = texte }

    var body: some View {
        Text(texte.uppercased())
            .font(AppTypography.metricLabel)
            .fontWeight(.medium)
            .tracking(AppTypography.metricLabelTracking * 0.5)
            .foregroundStyle(AppDesign.captionColor)
    }
}

private struct SimSeparateur: View {
    var body: some View {
        Divider().padding(.vertical, 10)
    }
}

private struct SimLigneMontant: View {
    let libelle: String
    let valeur: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(libelle)
                .font(.subheadline)
                .foregroundStyle(AppDesign.bodyColor)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Text(valeur)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(AppDesign.titleColor)
                .contentTransition(.numericText())
        }
    }
}

private struct SimStat: View {
    let titre: String
    let valeur: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SimLibelle(titre)
            Text(valeur)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(AppDesign.titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Barre horizontale empilée (capital / intérêts / assurance) avec légende.
private struct SimBarreRepartition: View {
    struct Part: Identifiable {
        let libelle: String
        let valeur: Double
        let couleur: Color
        var id: String { libelle }
    }

    let parts: [Part]
    let eur: (Double) -> String

    private var total: Double { parts.map(\.valeur).reduce(0, +) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts.filter { $0.valeur > 0 }) { p in
                        Rectangle()
                            .fill(p.couleur)
                            .frame(width: max(2, (geo.size.width - 4) * (total > 0 ? p.valeur / total : 0)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                ForEach(parts) { p in
                    HStack(spacing: 8) {
                        Circle().fill(p.couleur).frame(width: 8, height: 8)
                        Text(p.libelle)
                            .font(.caption)
                            .foregroundStyle(AppDesign.bodyColor)
                        Spacer(minLength: 8)
                        Text(eur(p.valeur))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppDesign.titleColor)
                            .contentTransition(.numericText())
                        Text(ProjetFormat.pourcent(total > 0 ? p.valeur / total : 0))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                            .frame(minWidth: 42, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Jauge d'endettement vs seuil de 35 % : vert sous 30 %, orange jusqu'à 35 %, rouge au-delà.
private struct SimJaugeEndettement: View {
    let titre: String
    let taux: Double
    let explication: String
    var detailCalcul: String? = nil

    @State private var detailOuvert = false

    private let seuil = ProjetLocatifResultat.seuilEndettement
    private let vigilance = 0.30
    /// Échelle de la jauge : 0 → 50 %.
    private let echelle = 0.5

    private var couleur: Color {
        if taux > seuil { return AppDesign.brickRed }
        if taux > vigilance { return AppDesign.orange }
        return AppDesign.income
    }

    private var statut: String {
        if taux > seuil { return "Au-dessus de 35 %" }
        if taux > vigilance { return "Proche de la limite" }
        return "Sous la limite"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(titre)
                        .font(.headline)
                        .foregroundStyle(AppDesign.titleColor)
                    Text(statut)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(couleur)
                        .contentTransition(.opacity)
                }
                Spacer()
                Text(ProjetFormat.pourcent(taux))
                    .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(couleur)
                    .contentTransition(.numericText())
            }

            jauge

            Text(explication)
                .font(.caption)
                .foregroundStyle(AppDesign.bodyColor)
                .fixedSize(horizontal: false, vertical: true)

            if let detailCalcul {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(AppMotion.cardSpring) { detailOuvert.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Détail du calcul")
                            Image(systemName: "chevron.down")
                                .rotationEffect(.degrees(detailOuvert ? 180 : 0))
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppDesign.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(detailOuvert ? "Masque le détail" : "Affiche le détail")
                    FoldReveal(isOpen: detailOuvert) {
                        Text(detailCalcul)
                            .font(.caption2)
                            .foregroundStyle(AppDesign.captionColor)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.easeShort, value: taux)
        .accessibilityElement(children: .contain)
    }

    private var jauge: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = geo.size.width
                let x = w * min(max(taux, 0), echelle) / echelle
                let xSeuil = w * seuil / echelle
                ZStack(alignment: .leading) {
                    Capsule().fill(AppDesign.captionColor.opacity(0.15))
                    Capsule().fill(couleur).frame(width: max(8, x))
                    Rectangle()
                        .fill(AppDesign.titleColor.opacity(0.7))
                        .frame(width: 2, height: 16)
                        .offset(x: xSeuil - 1)
                }
                .frame(height: 10)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 16)
            GeometryReader { geo in
                Text("35 %")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize()
                    .position(x: geo.size.width * seuil / echelle, y: geo.size.height / 2)
            }
            .frame(height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(titre)
        .accessibilityValue("\(ProjetFormat.pourcent(taux)), \(statut.lowercased()), seuil 35 %")
    }
}

/// Carte de paramètres en brouillon, avec bouton d'enregistrement visible seulement si modifié.
private struct SimCarteParametres<Content: View>: View {
    let titre: String
    let modifie: Bool
    let enregistrer: () -> Void
    let annuler: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(titre)
                    .font(.headline)
                    .foregroundStyle(AppDesign.titleColor)
                Spacer()
                if modifie {
                    Text("Non enregistré")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppDesign.orange)
                        .transition(.opacity)
                }
            }
            .padding(.bottom, 14)

            content
                .font(.subheadline)

            if modifie {
                HStack(spacing: 10) {
                    Button("Annuler", action: annuler)
                        .buttonStyle(.bordered)
                        .tint(AppDesign.captionColor)
                    Button(action: enregistrer) {
                        Text("Enregistrer")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppDesign.accent)
                }
                .controlSize(.large)
                .padding(.top, 16)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.cardSpring, value: modifie)
    }
}

/// Section repliable à l'intérieur d'une carte (paramètres secondaires).
private struct SimRepliable<Content: View>: View {
    let titre: String
    let resume: String
    @Binding var ouvert: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AppMotion.cardSpring) { ouvert.toggle() }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titre)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.titleColor)
                        if !ouvert {
                            Text(resume)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(AppDesign.captionColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .rotationEffect(.degrees(ouvert ? 180 : 0))
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .background(AppDesign.captionColor.opacity(0.08), in: RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(ouvert ? "déplié" : "replié")
            .accessibilityHint(resume)

            FoldReveal(isOpen: ouvert) {
                content.padding(.top, 12)
            }
        }
    }
}

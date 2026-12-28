import SwiftUI
import Charts

/// Vue d'ensemble : un chiffre héros (épargne disponible à l'horizon), le budget mensuel
/// avec la répartition des salaires, puis le patrimoine net. Le détail est replié.
struct ProjetVueEnsembleView: View {
    @Bindable var vm: ProjetViewModel

    var body: some View {
        LazyVStack(spacing: AppSpacing.section) {
            if vm.estExemple { exemple }
            // Affichage en courbe : ces chiffres sont dans l'en-tête.
            if !CurveDesign.isActive { ProjetHeroEpargneCarte(vm: vm) }
            ProjetSalairesCarte(vm: vm)
            ProjetPatrimoineCarte(vm: vm)
        }
    }

    private var exemple: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Chiffres d’exemple")
                .font(.headline)
                .foregroundStyle(AppDesign.titleColor)
            Text("Importe ta sauvegarde pour retrouver les tiens, ou modifie ceux-ci.")
                .font(.subheadline)
                .foregroundStyle(AppDesign.captionColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}

// MARK: - Héros : épargne disponible à l'horizon

private struct ProjetHeroEpargneCarte: View {
    @Bindable var vm: ProjetViewModel

    private var proj: ProjetProjection { vm.projection }

    var body: some View {
        let horizon = vm.parametres.horizon.libelle
        let aujourdHui = vm.etatAujourdhui?.disponible ?? 0
        let ecart = proj.disponibleHorizon - aujourdHui

        VStack(alignment: .leading, spacing: 16) {
            ProjetChiffreHero(
                titre: "Épargne disponible · \(horizon)",
                valeur: vm.eur(proj.disponibleHorizon),
                detail: "\(signe(ecart)) par rapport à aujourd'hui (\(vm.eur(aujourdHui)))"
            )

            Divider().opacity(0.5)

            HStack(alignment: .top, spacing: 12) {
                ProjetChiffreCle(
                    titre: "Épargne totale",
                    valeur: vm.eur(proj.totalHorizon),
                    detail: "dont \(vm.eur(proj.bloqueHorizon)) bloqués"
                )
                if proj.apportDebloque > 0 {
                    ProjetChiffreCle(
                        titre: "Débloquée pour l'achat",
                        valeur: vm.eur(proj.apportDebloque),
                        detail: "apport"
                    )
                }
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
        .animation(AppMotion.easeShort, value: proj.disponibleHorizon)
    }

    private func signe(_ v: Double) -> String {
        guard !vm.masquer else { return vm.eur(v) }
        return (v > 0 ? "+" : "") + vm.eur(v)
    }
}

// MARK: - Budget mensuel & où va chaque salaire

struct ProjetSalairesCarte: View {
    @Bindable var vm: ProjetViewModel
    @State private var selection: String?

    private struct Segment: Identifiable {
        let id: String
        let personne: String
        let categorie: String
        let valeur: Double
    }

    private static let categories = ["Commun", "Épargne", "Perso", "Reste à vivre"]
    private static let personnes: [ProjetBloc] = [.personne1, .personne2]

    private var b: ProjetBudgetResultat { vm.budget }

    private func segments(_ bloc: ProjetBloc) -> [(String, Double)] {
        [
            ("Commun", b.versementCommun(bloc)),
            ("Épargne", b.epargne(bloc)),
            ("Perso", b.sortiesPerso(bloc) - b.epargne(bloc)),
            ("Reste à vivre", max(0, b.resteAVivre(bloc))),
        ]
    }

    private var donnees: [Segment] {
        Self.personnes.flatMap { bloc in
            segments(bloc).map { Segment(id: "\(bloc.rawValue)-\($0.0)", personne: vm.nom(bloc), categorie: $0.0, valeur: $0.1) }
        }
    }

    private var blocSelectionne: ProjetBloc? {
        guard let selection else { return nil }
        return Self.personnes.first { vm.nom($0) == selection }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProjetTitreCarte(
                titre: "Budget mensuel",
                sousTitre: "\(vm.parametres.scenario.libelle) · partage \(vm.parametres.partage.libelle)"
            )

            HStack(alignment: .top, spacing: 12) {
                ForEach(Self.personnes, id: \.self) { bloc in
                    let r = b.resteAVivre(bloc)
                    ProjetChiffreCle(
                        titre: "Reste à vivre \(vm.nom(bloc))",
                        valeur: vm.eur(r),
                        detail: "par mois, tout payé",
                        couleur: r >= 0 ? AppDesign.income : AppDesign.brickRed
                    )
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                enteteSelection
                graphique
                legende
            }

            Divider().opacity(0.5)

            ProjetDetailRepliable {
                ProjetLigneDetail(titre: "Revenus du foyer", valeur: vm.eur(b.revenus))
                ProjetLigneDetail(
                    titre: "Dépenses communes", valeur: vm.eur(b.commun),
                    detail: "\(vm.nom(.personne1)) \(vm.eur(b.versementCommun(.personne1))) · \(vm.nom(.personne2)) \(vm.eur(b.versementCommun(.personne2)))"
                )
                ProjetLigneDetail(
                    titre: "Mensualité du prêt", valeur: vm.eur(b.pret),
                    detail: "\(ProjetFormat.pourcent(b.partPret)) des revenus"
                )
                ProjetLigneDetail(
                    titre: "Épargne à deux", valeur: vm.eur(b.epargneFoyer),
                    detail: "\(vm.nom(.personne1)) \(vm.eur(b.epargnePersonne1)) · \(vm.nom(.personne2)) \(vm.eur(b.epargnePersonne2))"
                )
            }
        }
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.easeShort, value: selection)
    }

    /// Ligne fixe au-dessus du graphique : consigne, ou total d'entrées de la personne touchée.
    private var enteteSelection: some View {
        Group {
            if let bloc = blocSelectionne {
                Text("\(vm.nom(bloc)) · \(vm.eur(b.entrees(bloc))) d'entrées")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
            } else {
                Text("Où va chaque salaire · touchez une barre")
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentTransition(.opacity)
    }

    private var graphique: some View {
        Chart(donnees) { s in
            BarMark(
                x: .value("Montant", s.valeur),
                y: .value("Personne", s.personne),
                height: .ratio(0.62)
            )
            .foregroundStyle(by: .value("Poste", s.categorie))
            .opacity(selection == nil || selection == s.personne ? 1 : 0.35)
            .annotation(position: .top, alignment: .leading, spacing: 3) {
                // Prénom collé au-dessus de sa barre (une seule fois, sur le 1er segment).
                if s.categorie == Self.categories.first {
                    Text(s.personne)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppDesign.bodyColor)
                        .fixedSize()
                }
            }
        }
        .chartForegroundStyleScale(domain: Self.categories, range: Self.categories.map(couleur))
        .chartLegend(.hidden)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text(vm.masquer ? "•••" : ProjetAxe.compact(d))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onTapGesture { lieu in
                        guard let cadre = proxy.plotFrame else { return }
                        let y = lieu.y - geo[cadre].origin.y
                        guard let nom: String = proxy.value(atY: y) else { return }
                        HapticService.selection()
                        selection = selection == nom ? nil : nom
                    }
            }
        }
        .frame(height: 110)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Répartition des salaires")
        .accessibilityValue(Self.personnes.map { bloc in
            "\(vm.nom(bloc)) : " + segments(bloc).map { "\($0.0) \(vm.eur($0.1))" }.joined(separator: ", ")
        }.joined(separator: ". "))
    }

    /// Légende 2 × 2 de hauteur fixe ; montre les montants de la personne sélectionnée.
    private var legende: some View {
        let valeurs = blocSelectionne.map { segments($0) }
        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 12, alignment: .leading), GridItem(.flexible(), alignment: .leading)],
            alignment: .leading, spacing: 6
        ) {
            ForEach(Array(Self.categories.enumerated()), id: \.offset) { i, cat in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(couleur(cat))
                        .frame(width: 10, height: 10)
                    Text(cat)
                        .font(.caption)
                        .foregroundStyle(AppDesign.bodyColor)
                    if let valeurs {
                        Spacer(minLength: 4)
                        Text(vm.eur(valeurs[i].1))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppDesign.titleColor)
                            .contentTransition(.numericText())
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        }
    }

    private func couleur(_ c: String) -> Color {
        switch c {
        case "Commun": return ProjetCouleurs.commun
        case "Épargne": return ProjetCouleurs.epargne
        case "Perso": return ProjetCouleurs.perso
        default: return ProjetCouleurs.reste
        }
    }
}

// MARK: - Patrimoine net

struct ProjetPatrimoineCarte: View {
    @Bindable var vm: ProjetViewModel
    @State private var selection: Date?

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let serie: String
        let valeur: Double
    }

    private static let series = ["Épargne", "Appartement net"]

    private var points: [ProjetPatrimoinePoint] { vm.simulation.patrimoine }

    private var donnees: [Point] {
        points.flatMap { pt in
            [
                Point(id: "e\(pt.id)", date: pt.mois.date, serie: "Épargne", valeur: pt.epargne),
                Point(id: "a\(pt.id)", date: pt.mois.date, serie: "Appartement net", valeur: pt.appartNet),
            ]
        }
    }

    private var pointSelectionne: ProjetPatrimoinePoint? {
        guard let selection else { return nil }
        let m = YearMonth(date: selection)
        return points.first { $0.mois == m } ?? (m > (points.last?.mois ?? m) ? points.last : points.first)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProjetTitreCarte(titre: "Patrimoine net", sousTitre: "Épargne + part nette de l'appartement")
            if let affiche = pointSelectionne ?? points.last {
                entete(affiche, selectionne: pointSelectionne != nil)
                chart
            } else {
                Text("Le crédit commence après l'horizon choisi.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
            }

            Divider().opacity(0.5)

            ProjetDetailRepliable(titre: "Hypothèses", titreOuvert: "Masquer les hypothèses") {
                ProjetChampMontant(titre: "Prix de l'appartement", valeur: $vm.parametres.prixAppart, decimales: 0)
                ProjetChampMontant(titre: "Part de \(vm.nom(.personne1))", valeur: $vm.parametres.partAppartPct, suffixe: "%", decimales: 1)
                ProjetChoixMois(titre: "Début du crédit", mois: $vm.parametres.creditDebut)
                Text("Valorisation : 0 / 1 / 2 % par an selon le rendement. Capital restant dû calculé avec les paramètres de l'onglet Crédit.")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline)
        }
        .padding(AppDesign.cardPadding)
        .appCard()
    }

    /// Bloc de hauteur fixe au-dessus du graphique : il affiche le mois touché (ou le dernier)
    /// et sert de légende. Rien n'est inséré ni superposé au graphique.
    private func entete(_ pt: ProjetPatrimoinePoint, selectionne: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(selectionne ? pt.mois.libelle.capitalized : "En \(pt.mois.libelle)")
                .font(.caption.weight(.medium))
                .foregroundStyle(selectionne ? AppDesign.accent : AppDesign.captionColor)
                .lineLimit(1)
            Text(vm.eur(pt.total))
                .font(.system(.title2, design: .rounded).weight(.bold))
                .foregroundStyle(AppDesign.titleColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
            HStack(spacing: 14) {
                valeurSerie("Épargne", pt.epargne, ProjetCouleurs.epargne)
                valeurSerie("Appart. net", pt.appartNet, ProjetCouleurs.appart)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(AppMotion.listSegment, value: pt.id)
        .accessibilityElement(children: .combine)
    }

    private func valeurSerie(_ libelle: String, _ v: Double, _ c: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(c)
                .frame(width: 10, height: 10)
            Text(libelle)
                .font(.caption)
                .foregroundStyle(AppDesign.bodyColor)
            Text(vm.eur(v))
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppDesign.titleColor)
                .contentTransition(.numericText())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var pasAnnees: Int {
        guard let d = points.first?.mois.date, let f = points.last?.mois.date else { return 1 }
        return ProjetAxe.pasAnnees(de: d, a: f, max: 4)
    }

    private var chart: some View {
        Chart {
            ForEach(donnees) { d in
                AreaMark(
                    x: .value("Mois", d.date, unit: .month),
                    y: .value("Montant", d.valeur),
                    stacking: .standard
                )
                .foregroundStyle(by: .value("Série", d.serie))
                .interpolationMethod(.monotone)
            }
            if let pt = pointSelectionne {
                RuleMark(x: .value("Mois", pt.mois.date, unit: .month))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(
                    x: .value("Mois", pt.mois.date, unit: .month),
                    y: .value("Montant", pt.total)
                )
                .symbolSize(60)
                .foregroundStyle(AppDesign.titleColor)
            }
        }
        .chartForegroundStyleScale(domain: Self.series, range: [ProjetCouleurs.epargne.opacity(0.85), ProjetCouleurs.appart.opacity(0.85)])
        .chartLegend(.hidden)
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: .stride(by: .year, count: pasAnnees)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.year(), centered: false)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let d = v.as(Double.self) {
                        Text(vm.masquer ? "•••" : ProjetAxe.compact(d))
                    }
                }
            }
        }
        .frame(height: 190)
        .sensoryFeedback(.selection, trigger: pointSelectionne?.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Patrimoine net")
        .accessibilityValue(points.last.map { "\(vm.eur($0.total)) en \($0.mois.libelle)" } ?? "")
    }
}

import SwiftUI
import SwiftData
import Charts

/// Écran « Épargne » du module Projet : graphique + chiffres clés en haut,
/// le détail derrière trois onglets internes (Synthèse / Mois par mois / Mouvements).
struct ProjetEpargneView: View {
    @Bindable var vm: ProjetViewModel
    @State private var edition: EditionMouvement?
    @State private var onglet: Onglet = .synthese

    enum EditionMouvement: Identifiable {
        case nouveau
        case depensePonctuelle
        case existant(ProjetMouvementEpargne)

        var id: String {
            switch self {
            case .nouveau: return "new"
            case .depensePonctuelle: return "depense"
            case .existant(let m): return m.id.uuidString
            }
        }
    }

    fileprivate enum Onglet: String, CaseIterable, Identifiable {
        case synthese, tableau, mouvements
        var id: String { rawValue }
        var titre: String {
            switch self {
            case .synthese: return "Synthèse"
            case .tableau: return "Mois par mois"
            case .mouvements: return "Mouvements"
            }
        }
    }

    var body: some View {
        LazyVStack(spacing: AppSpacing.section) {
            ProjetEpargneGraphique(vm: vm)

            Picker("Affichage", selection: $onglet.animation(AppMotion.easeShort)) {
                ForEach(Onglet.allCases) { Text($0.titre).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: onglet)

            Group {
                switch onglet {
                case .synthese:
                    ProjetEpargneSynthese(vm: vm)
                case .tableau:
                    ProjetTableauMois(vm: vm)
                case .mouvements:
                    VStack(spacing: AppSpacing.section) {
                        ProjetSoldesReelsCarte(vm: vm)
                        ProjetMouvementsApercu(vm: vm, edition: $edition)
                    }
                }
            }
            .transition(.opacity)
        }
        .sheet(item: $edition) { e in
            ProjetEditionSheet(vm: vm, edition: e)
        }
    }
}

// MARK: - Outils partagés du fichier

private enum EpargneFormat {
    /// Libellé d'axe compact au format français : « 850 € », « 4,5 k€ », « 32 k€ », « 1,2 M€ ».
    static func compact(_ v: Double) -> String {
        let a = abs(v)
        func unDecimal(_ x: Double) -> String {
            let s = String(format: "%.1f", x)
            return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s).replacingOccurrences(of: ".", with: ",")
        }
        if a >= 1_000_000 { return unDecimal(v / 1_000_000) + " M€" }
        if a >= 10_000 { return "\(Int((v / 1000).rounded())) k€" }
        if a >= 1000 { return unDecimal(v / 1000) + " k€" }
        if a < 0.5 { return "0" }
        return "\(Int(v.rounded())) €"
    }
}

/// Carte à en-tête cliquable qui replie son contenu.
private struct ProjetCarteRepliable<Content: View>: View {
    let titre: String
    var resume: String? = nil
    @Binding var ouvert: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AppMotion.cardSpring) { ouvert.toggle() }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    ProjetTitreCarte(titre: titre, sousTitre: ouvert ? nil : resume)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .rotationEffect(.degrees(ouvert ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(ouvert ? "Replier la section" : "Déplier la section")

            FoldReveal(isOpen: ouvert) {
                content.padding(.top, AppSpacing.titleToContent)
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}

// MARK: - Graphique de projection

struct ProjetEpargneGraphique: View {
    @Bindable var vm: ProjetViewModel
    @State private var selection: Date?
    @State private var mode: Mode = .comptes

    fileprivate enum Mode: String, CaseIterable, Identifiable {
        case comptes, disponibilite
        var id: String { rawValue }
        var titre: String { self == .comptes ? "Par compte" : "Dispo / bloqué" }
    }

    private struct Point: Identifiable {
        let id: String
        let date: Date
        let serie: String
        let valeur: Double
    }

    private struct Repere: Identifiable {
        enum Genre: Int, CaseIterable { case plafond, liberation, achat }
        let genre: Genre
        let mois: YearMonth
        /// Décalage vertical quand deux repères sont trop proches.
        var niveau = 0
        var id: String { "\(genre.rawValue)-\(mois.code)" }

        var icone: String {
            switch genre {
            case .plafond: return "flag.fill"
            case .liberation: return "lock.open.fill"
            case .achat: return "house.fill"
            }
        }

        var couleur: Color {
            switch genre {
            case .plafond: return AppDesign.warmGold
            case .liberation: return AppDesign.income
            case .achat: return AppDesign.settingsPurple
            }
        }

        var libelle: String {
            switch genre {
            case .plafond: return "Plafond Livret A"
            case .liberation: return "Libération PEE"
            case .achat: return "Achat"
            }
        }
    }

    private static let disponible = "Disponible"
    private static let bloque = "Bloqué"
    private let hauteurGraphique: CGFloat = 230

    private var proj: ProjetProjection { vm.projection }

    /// PEE bloqué et PER regroupés en une seule série.
    private var comptesAffiches: [String] { ProjetComptes.affiches(proj.comptes) }

    /// Comptes ayant au moins un solde non nul sur la période.
    private var comptesActifs: [String] {
        comptesAffiches.filter { c in proj.mois.contains { $0.soldeAffiche(c) > 0.5 } }
    }

    private var series: [String] {
        mode == .comptes ? comptesActifs : [Self.disponible, Self.bloque]
    }

    private func couleur(_ serie: String) -> Color {
        switch mode {
        case .comptes: return ProjetCouleurs.compte(serie, parmi: comptesAffiches)
        case .disponibilite: return serie == Self.disponible ? AppDesign.income : AppDesign.orange
        }
    }

    private func valeur(_ serie: String, _ e: ProjetMoisProjection) -> Double {
        switch mode {
        case .comptes: return max(0, e.soldeAffiche(serie))
        case .disponibilite: return max(0, serie == Self.disponible ? e.disponible : e.bloque)
        }
    }

    private var points: [Point] {
        proj.mois.flatMap { e in
            series.map { s in
                Point(id: "\(e.id)-\(s)", date: e.mois.date, serie: s, valeur: valeur(s, e))
            }
        }
    }

    private var reperes: [Repere] {
        guard let debut = proj.debut?.mois, let fin = proj.fin?.mois else { return [] }
        var res: [Repere] = []
        for m in proj.moments {
            switch m.genre {
            case .plafondLivretA: res.append(Repere(genre: .plafond, mois: m.mois))
            case .liberationPEE: res.append(Repere(genre: .liberation, mois: m.mois))
            case .mouvements: break
            }
        }
        if let achat = vm.mouvements.first(where: {
            $0.montant < 0 && ProjetTexte.contient($0.libelle, unDe: ["achat", "apport"])
        }) {
            res.append(Repere(genre: .achat, mois: achat.mois))
        }
        var vus = Set<String>()
        let tries = res.filter { $0.mois >= debut && $0.mois <= fin && vus.insert($0.id).inserted }
            .sorted { $0.mois < $1.mois }
        // Écart minimal ~ 4 % de la période, sinon on empile les pastilles.
        let ecartMin = max(2, (fin.months(since: debut) + 1) / 25)
        var places: [Repere] = []
        for var r in tries {
            let voisins = places.filter { abs(r.mois.months(since: $0.mois)) < ecartMin }
            while voisins.contains(where: { $0.niveau == r.niveau }) { r.niveau += 1 }
            places.append(r)
        }
        return places
    }

    private var maxTotal: Double { max(proj.mois.map(\.total).max() ?? 0, 1) }
    private var yMax: Double { maxTotal * 1.16 }
    private var yRepere: Double { maxTotal * 1.08 }

    private var domaineX: ClosedRange<Date> {
        let d = proj.debut?.mois ?? .current
        let f = proj.fin?.mois ?? d
        return d.date...f.adding(months: 1).date
    }

    /// 1er janvier de chaque année couverte (graduations annuelles).
    private var graduations: [Date] {
        guard let d = proj.debut?.mois, let f = proj.fin?.mois else { return [] }
        let premiere = d.month == 1 ? d.year : d.year + 1
        guard premiere <= f.year else { return [d.date] }
        return (premiere...f.year).map { YearMonth($0, 1).date }
    }

    private var etatSelectionne: ProjetMoisProjection? {
        guard let selection else { return nil }
        return proj.etat(au: YearMonth(date: selection))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Affichage en courbe : déjà dans l'en-tête.
            if !CurveDesign.isActive { chiffresCles }

            HStack(alignment: .center) {
                Text("Projection")
                    .font(.headline)
                    .foregroundStyle(AppDesign.titleColor)
                Spacer(minLength: 8)
                Picker("Séries", selection: $mode.animation(AppMotion.easeMedium)) {
                    ForEach(Mode.allCases) { Text($0.titre).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
            }

            graphique
                .frame(height: hauteurGraphique)

            legende
        }
        .padding(AppDesign.cardPadding)
        .appCard()
        .animation(AppMotion.easeMedium, value: vm.parametres)
        .animation(AppMotion.easeMedium, value: vm.mouvements.count)
    }

    // MARK: Chiffres clés

    private var chiffresCles: some View {
        let annee = String(vm.parametres.horizon.year)
        return HStack(alignment: .top, spacing: 0) {
            chiffre("Dispo auj.", vm.eur(vm.etatAujourdhui?.disponible ?? 0), couleur: AppDesign.titleColor)
            separateur
            chiffre("Dispo fin \(annee)", vm.eur(proj.disponibleHorizon), couleur: AppDesign.income)
            separateur
            chiffre("Total fin \(annee)", vm.eur(proj.totalHorizon), couleur: AppDesign.titleColor)
        }
    }

    private var separateur: some View {
        Rectangle()
            .fill(AppDesign.captionColor.opacity(0.2))
            .frame(width: 1, height: 34)
            .padding(.horizontal, 8)
    }

    private func chiffre(_ titre: String, _ valeur: String, couleur: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(titre.uppercased())
                .font(AppTypography.metricLabel)
                .fontWeight(.medium)
                .tracking(AppTypography.metricLabelTracking * 0.5)
                .foregroundStyle(AppDesign.captionColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(valeur)
                .font(.system(.callout, design: .rounded).weight(.bold).monospacedDigit())
                .foregroundStyle(couleur)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Graphique

    private var graphique: some View {
        let couleurs = series.map(couleur)
        let reperes = self.reperes
        let sel = etatSelectionne
        return Chart {
            ForEach(points) { p in
                AreaMark(
                    x: .value("Mois", p.date, unit: .month),
                    y: .value("Montant", p.valeur),
                    stacking: .standard
                )
                .foregroundStyle(by: .value("Série", p.serie))
                .interpolationMethod(.monotone)
                .opacity(sel == nil ? 0.85 : 0.55)
                .accessibilityLabel(p.serie)
                .accessibilityValue(vm.eur(p.valeur))
            }

            ForEach(reperes) { r in
                RuleMark(x: .value("Mois", r.mois.date, unit: .month))
                    .foregroundStyle(r.couleur.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                PointMark(
                    x: .value("Mois", r.mois.date, unit: .month),
                    y: .value("Repère", yRepere - Double(r.niveau) * maxTotal * 0.09)
                )
                .symbol {
                    Image(systemName: r.icone)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(r.couleur))
                }
                .accessibilityLabel(r.libelle)
                .accessibilityValue(r.mois.libelle)
            }

            if let s = sel {
                RuleMark(x: .value("Mois", s.mois.date, unit: .month))
                    .foregroundStyle(AppDesign.titleColor.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top,
                        alignment: .center,
                        spacing: 0,
                        overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))
                    ) {
                        bulle(s)
                    }
                PointMark(
                    x: .value("Mois", s.mois.date, unit: .month),
                    y: .value("Total", s.total)
                )
                .symbolSize(40)
                .foregroundStyle(AppDesign.titleColor)
            }
        }
        .chartForegroundStyleScale(domain: series, range: couleurs)
        .chartLegend(.hidden)
        .chartXScale(domain: domaineX)
        .chartYScale(domain: 0...yMax)
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: graduations) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.25))
                AxisTick(length: 3)
                    .foregroundStyle(AppDesign.captionColor.opacity(0.4))
                AxisValueLabel(collisionResolution: .greedy(minimumSpacing: 4)) {
                    if let d = v.as(Date.self) {
                        Text(etiquetteAnnee(d))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { v in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .foregroundStyle(AppDesign.captionColor.opacity(0.25))
                AxisValueLabel {
                    if let d = v.as(Double.self), d <= maxTotal * 1.04 {
                        Text(vm.masquer ? "•••" : EpargneFormat.compact(d))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: etatSelectionne?.mois.code)
    }

    private func etiquetteAnnee(_ d: Date) -> String {
        let annee = YearMonth(date: d).year
        return graduations.count > 8 ? "’" + String(format: "%02d", annee % 100) : String(annee)
    }

    private func bulle(_ e: ProjetMoisProjection) -> some View {
        let lignes: [(libelle: String, valeur: String, couleur: Color?)] = series
            .filter { valeur($0, e) > 0.5 }
            .map { ($0, vm.eur(valeur($0, e)), couleur($0)) }
        return ProjetInfoBulle(titre: "\(e.mois.libelle.capitalized) · \(vm.eur(e.total))", lignes: lignes)
            .padding(.horizontal, 4)
    }

    // MARK: Légende

    private var legende: some View {
        let reperesPresents = Repere.Genre.allCases.compactMap { g in reperes.first { $0.genre == g } }
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .leading), GridItem(.flexible(), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(series, id: \.self) { s in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(couleur(s))
                            .frame(width: 10, height: 10)
                        Text(s)
                            .font(.caption)
                            .foregroundStyle(AppDesign.bodyColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if mode == .comptes, ProjetComptes.estBloque(s) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8))
                                .foregroundStyle(AppDesign.captionColor)
                                .accessibilityLabel("bloqué")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !reperesPresents.isEmpty {
                HStack(spacing: 12) {
                    ForEach(reperesPresents) { r in
                        HStack(spacing: 4) {
                            Image(systemName: r.icone)
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 13, height: 13)
                                .background(Circle().fill(r.couleur))
                            Text(r.libelle)
                                .font(.caption2)
                                .foregroundStyle(AppDesign.captionColor)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .minimumScaleFactor(0.85)
            }
            Text("Touchez ou glissez sur le graphique pour le détail d'un mois.")
                .font(.caption2)
                .foregroundStyle(AppDesign.captionColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Onglet Synthèse

private struct ProjetEpargneSynthese: View {
    @Bindable var vm: ProjetViewModel
    @State private var comptesOuvert = true
    @State private var etapesOuvert = true
    @State private var toutesEtapes = false
    @State private var etapesDepliees: Set<String> = []
    @State private var hypothesesOuvert = false

    private var proj: ProjetProjection { vm.projection }
    private let etapesVisibles = 3

    var body: some View {
        LazyVStack(spacing: AppSpacing.section) {
            ProjetCarteRepliable(titre: "Par compte", resume: "\(ProjetComptes.affiches(proj.comptes).count) comptes", ouvert: $comptesOuvert) {
                tableauComptes
            }
            if !proj.moments.isEmpty {
                ProjetCarteRepliable(
                    titre: "Étapes clés",
                    resume: "\(proj.moments.count) étape\(proj.moments.count > 1 ? "s" : "")",
                    ouvert: $etapesOuvert
                ) {
                    etapes
                }
            }
            ProjetCarteRepliable(titre: "Hypothèses", resume: resumeHypotheses, ouvert: $hypothesesOuvert) {
                reglages
            }
        }
    }

    // MARK: Par compte

    private var tableauComptes: some View {
        let aujourdHui = vm.etatAujourdhui
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 9) {
            GridRow {
                Text("Compte")
                Text("Aujourd'hui").gridColumnAlignment(.trailing)
                Text("Fin \(String(vm.parametres.horizon.year))").gridColumnAlignment(.trailing)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(AppDesign.captionColor)

            let comptes = ProjetComptes.affiches(proj.comptes)
            ForEach(comptes, id: \.self) { c in
                GridRow {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(ProjetCouleurs.compte(c, parmi: comptes))
                            .frame(width: 8, height: 8)
                        (Text(c) + (ProjetComptes.estBloque(c)
                            ? Text(" \(Image(systemName: "lock.fill"))").font(.caption2).foregroundColor(AppDesign.orange)
                            : Text("")))
                            .font(.subheadline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(ProjetComptes.estBloque(c) ? "\(c), bloqué" : c)
                    }
                    Text(vm.eur(aujourdHui?.soldeAffiche(c) ?? 0))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(AppDesign.bodyColor)
                    Text(vm.eur(proj.fin?.soldeAffiche(c) ?? 0))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .accessibilityElement(children: .combine)
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            GridRow {
                Text("Total").font(.subheadline.weight(.bold))
                Text(vm.eur(aujourdHui?.total ?? 0)).font(.subheadline.weight(.bold).monospacedDigit())
                Text(vm.eur(proj.totalHorizon)).font(.subheadline.weight(.bold).monospacedDigit())
            }
            .accessibilityElement(children: .combine)
        }
        .foregroundStyle(AppDesign.titleColor)
        .contentTransition(.numericText())
    }

    // MARK: Étapes clés

    private func cle(_ m: ProjetMomentCle) -> String { "\(m.mois.code)-\(m.titre)" }

    private var etapes: some View {
        let visibles = toutesEtapes ? proj.moments : Array(proj.moments.prefix(etapesVisibles))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(visibles.enumerated()), id: \.offset) { i, m in
                ligneEtape(m, derniere: i == visibles.count - 1)
            }
            if proj.moments.count > etapesVisibles {
                Button {
                    withAnimation(AppMotion.cardSpring) { toutesEtapes.toggle() }
                } label: {
                    Text(toutesEtapes ? "Afficher moins" : "Voir les \(proj.moments.count) étapes")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 10)
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppDesign.accent)
            }
        }
    }

    private func ligneEtape(_ m: ProjetMomentCle, derniere: Bool) -> some View {
        let k = cle(m)
        let deplie = etapesDepliees.contains(k)
        return Button {
            withAnimation(AppMotion.easeMedium) {
                if deplie { etapesDepliees.remove(k) } else { etapesDepliees.insert(k) }
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Image(systemName: icone(m.genre))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(couleur(m.genre))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(couleur(m.genre).opacity(0.14)))
                    if !derniere {
                        Rectangle()
                            .fill(AppDesign.captionColor.opacity(0.2))
                            .frame(width: 1.5)
                            .frame(maxHeight: .infinity)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.mois.libelle.capitalized)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppDesign.captionColor)
                    Text(m.titre)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppDesign.titleColor)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let premier = m.details.first {
                        Text(premier)
                            .font(.caption)
                            .foregroundStyle(AppDesign.bodyColor)
                            .lineLimit(deplie ? nil : 1)
                            .multilineTextAlignment(.leading)
                    }
                    FoldReveal(isOpen: deplie) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(m.details.dropFirst(), id: \.self) { d in
                                Text(d)
                                    .font(.caption)
                                    .foregroundStyle(AppDesign.bodyColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(resumeSoldes(m.soldes))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppDesign.captionColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2)
                        }
                        .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, derniere ? 0 : 14)
                if !m.details.isEmpty {
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .rotationEffect(.degrees(deplie ? 180 : 0))
                        .padding(.top, 8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(deplie ? "Masquer le détail" : "Afficher le détail")
    }

    private func icone(_ g: ProjetMomentCle.Genre) -> String {
        switch g {
        case .mouvements: return "arrow.left.arrow.right"
        case .plafondLivretA: return "flag.fill"
        case .liberationPEE: return "lock.open.fill"
        }
    }

    private func couleur(_ g: ProjetMomentCle.Genre) -> Color {
        switch g {
        case .mouvements: return AppDesign.settingsBlue
        case .plafondLivretA: return AppDesign.warmGold
        case .liberationPEE: return AppDesign.income
        }
    }

    private func resumeSoldes(_ s: [String: Double]) -> String {
        let etat = ProjetMoisProjection(mois: .current, soldes: s)
        let comptes = ProjetComptes.affiches(proj.comptes).filter { abs(etat.soldeAffiche($0)) >= 0.5 }
            .map { "\($0) \(vm.eur(etat.soldeAffiche($0)))" }
            .joined(separator: " · ")
        return "Disponible \(vm.eur(etat.disponible)) · bloqué \(vm.eur(etat.bloque))\n\(comptes)"
    }

    // MARK: Hypothèses

    private var resumeHypotheses: String {
        let p = vm.parametres
        return "Fin \(String(p.horizon.year)) · +\(ProjetFormat.pourcent(p.hausseSalairePct / 100))/an · \(ProjetFormat.pourcent(p.partHausseEpargneePct / 100)) épargnée"
    }

    private var reglages: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Horizon")
                Spacer()
                Picker("Horizon", selection: $vm.parametres.horizon) {
                    ForEach(ProjetParametres.horizonsPossibles) { Text("fin \(String($0.year))").tag($0) }
                }
                .pickerStyle(.menu)
            }
            ProjetChampMontant(titre: "Hausse de salaire / an", valeur: $vm.parametres.hausseSalairePct, suffixe: "%", decimales: 2)
            ProjetChampMontant(titre: "Part de la hausse épargnée", valeur: $vm.parametres.partHausseEpargneePct, suffixe: "%", decimales: 0)
            Text("Hausse appliquée chaque janvier à partir de \(String(vm.parametres.epargneDebut.year + 1)). Rendement \(vm.parametres.rendement.libelle.lowercased()) : livrets \(ProjetFormat.pourcent(vm.parametres.rendement.tauxLivrets)), autres placements \(ProjetFormat.pourcent(vm.parametres.rendement.tauxAutres)) par an. L'épargne mensuelle (\(vm.eur(vm.budget.epargnePersonne1))) va sur le Livret A jusqu'au plafond, puis sur le PEA.")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(AppDesign.titleColor)
    }
}

// MARK: - Tableau mois par mois (colonnes « Mois » et « Total » figées)

struct ProjetTableauMois: View {
    @Bindable var vm: ProjetViewModel
    /// Année choisie (`nil` = année en cours par défaut).
    @State private var anneeChoisie: Int?
    /// Une ligne par fin d'année au lieu d'une année mois par mois.
    @State private var finsAnnee = false

    private let largeurMois: CGFloat = 64
    private let largeurColonne: CGFloat = 86
    private let largeurTotal: CGFloat = 88
    private let hauteurLigne: CGFloat = 32
    private let hauteurEntete: CGFloat = 36

    private var proj: ProjetProjection { vm.projection }

    private var annees: [Int] {
        Array(Set(proj.mois.map(\.mois.year))).sorted()
    }

    /// Année affichée ; `nil` = une ligne par fin d'année.
    private var annee: Int? {
        if finsAnnee { return nil }
        if let a = anneeChoisie, annees.contains(a) { return a }
        // Année en cours, ou la suivante s'il reste moins de 3 mois projetés cette année.
        let courante = YearMonth.current.year
        let moisCourante = proj.mois.filter { $0.mois.year == courante }.count
        if moisCourante >= 3 { return courante }
        if annees.contains(courante + 1) { return courante + 1 }
        return annees.contains(courante) ? courante : annees.first
    }

    private var lignes: [ProjetMoisProjection] {
        if let annee {
            return proj.mois.filter { $0.mois.year == annee }
        }
        guard let first = proj.debut else { return [] }
        let decembres = proj.mois.filter { $0.mois.month == 12 && $0.mois != first.mois }
        return [first] + decembres
    }

    private var moisAvecMouvement: Set<Int> { Set(vm.mouvements.map(\.moisCode)) }

    private var comptes: [String] { ProjetComptes.affiches(proj.comptes) }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
            HStack(alignment: .center, spacing: 8) {
                ProjetTitreCarte(
                    titre: "Mois par mois",
                    sousTitre: annee == nil ? "Soldes au 31 décembre" : "Soldes en fin de mois"
                )
                navigationAnnee
            }

            HStack(alignment: .top, spacing: 0) {
                colonneMois
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        // PEE bloqué et PER regroupés en une seule colonne.
                        ForEach(comptes, id: \.self) { c in
                            colonne(titre: c, largeur: largeurColonne) { l in
                                Text(vm.eur(l.soldeAffiche(c)))
                                    .foregroundStyle(abs(l.soldeAffiche(c)) < 0.5 ? AppDesign.captionColor : AppDesign.titleColor)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                colonne(titre: "Total", largeur: largeurTotal, fond: AppDesign.cardBackground) { l in
                    Text(vm.eur(l.total))
                        .fontWeight(.semibold)
                        .foregroundStyle(AppDesign.titleColor)
                }
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(AppDesign.captionColor.opacity(0.2))
                        .frame(width: 1)
                }
            }
            .font(.caption.monospacedDigit())
            .animation(AppMotion.easeShort, value: annee)

            if comptes.count > 2 {
                Label("Faites glisser les colonnes pour voir tous les comptes", systemImage: "arrow.left.and.right")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
            }
        }
        .padding(AppDesign.cardPadding)
        .appCard()
    }

    // MARK: Navigation par année

    private var navigationAnnee: some View {
        let idx = annee.flatMap { annees.firstIndex(of: $0) }
        return HStack(spacing: 2) {
            Button {
                if let idx, idx > 0 { changer(annees[idx - 1]) }
            } label: {
                Image(systemName: "chevron.left").frame(width: 28, height: 28)
            }
            .disabled(idx == nil || idx == 0)
            .accessibilityLabel("Année précédente")

            Menu {
                Picker("Période", selection: Binding(get: { annee ?? 0 }, set: { changer($0 == 0 ? nil : $0) })) {
                    Text("Fins d'année").tag(0)
                    ForEach(annees, id: \.self) { Text(String($0)).tag($0) }
                }
            } label: {
                Text(annee.map { String($0) } ?? "Fins d'année")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AppDesign.accent.opacity(0.12)))
            }

            Button {
                if let idx, idx < annees.count - 1 { changer(annees[idx + 1]) }
            } label: {
                Image(systemName: "chevron.right").frame(width: 28, height: 28)
            }
            .disabled(idx == nil || idx == annees.count - 1)
            .accessibilityLabel("Année suivante")
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(AppDesign.accent)
        .fixedSize()
    }

    private func changer(_ a: Int?) {
        withAnimation(AppMotion.easeShort) {
            finsAnnee = a == nil
            if let a { anneeChoisie = a }
        }
    }

    // MARK: Cellules

    private func estCourant(_ l: ProjetMoisProjection) -> Bool { l.mois == .current }

    private func fondLigne(_ i: Int, _ l: ProjetMoisProjection) -> Color {
        if estCourant(l) { return AppDesign.accent.opacity(0.12) }
        return i.isMultiple(of: 2) ? Color.clear : AppDesign.captionColor.opacity(0.06)
    }

    private func entete(_ t: String, largeur: CGFloat, alignement: Alignment) -> some View {
        Text(t)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppDesign.captionColor)
            .multilineTextAlignment(alignement == .leading ? .leading : .trailing)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 6)
            .frame(width: largeur, height: hauteurEntete, alignment: alignement)
            .overlay(alignment: .bottom) {
                Rectangle().fill(AppDesign.captionColor.opacity(0.25)).frame(height: 1)
            }
    }

    private var colonneMois: some View {
        VStack(alignment: .leading, spacing: 0) {
            entete(annee == nil ? "Fin" : "Mois", largeur: largeurMois, alignement: .leading)
            ForEach(Array(lignes.enumerated()), id: \.element.id) { i, l in
                HStack(spacing: 4) {
                    Text(annee == nil && l.mois.month == 12 ? String(l.mois.year) : l.mois.libelleCourt)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(estCourant(l) ? AppDesign.accent : AppDesign.titleColor)
                        .fontWeight(estCourant(l) ? .semibold : .regular)
                    if moisAvecMouvement.contains(l.mois.code) {
                        Circle()
                            .fill(AppDesign.settingsBlue)
                            .frame(width: 5, height: 5)
                            .accessibilityLabel("mouvement prévu")
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: largeurMois, height: hauteurLigne, alignment: .leading)
                .background(fondLigne(i, l))
            }
        }
        .background(AppDesign.cardBackground)
    }

    private func colonne<C: View>(
        titre: String,
        largeur: CGFloat,
        fond: Color = .clear,
        @ViewBuilder cellule: @escaping (ProjetMoisProjection) -> C
    ) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            entete(titre, largeur: largeur, alignement: .trailing)
            ForEach(Array(lignes.enumerated()), id: \.element.id) { i, l in
                cellule(l)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(width: largeur, height: hauteurLigne, alignment: .trailing)
                    .background(fondLigne(i, l))
            }
        }
        .background(fond)
    }
}

// MARK: - Onglet Mouvements

private struct ProjetLigneMouvement: View {
    @Bindable var vm: ProjetViewModel
    let mouvement: ProjetMouvementEpargne
    var afficherAnnee = true

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(mouvement.libelle.isEmpty ? mouvement.compte : mouvement.libelle)
                    .font(AppTypography.rowTitle.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text("\(afficherAnnee ? mouvement.mois.libelle : mouvement.mois.libelle.components(separatedBy: " ").first ?? "") · \(mouvement.compte)")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppDesign.captionColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text((mouvement.montant >= 0 ? "+" : "−") + vm.eur(abs(mouvement.montant)))
                .font(AppTypography.rowAmount.weight(.semibold).monospacedDigit())
                .foregroundStyle(mouvement.montant >= 0 ? AppDesign.income : AppDesign.brickRed)
                .lineLimit(1)
                .layoutPriority(1)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(AppDesign.captionColor.opacity(0.6))
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Modifier le mouvement")
    }
}

/// Aperçu : boutons d'ajout + 5 prochains mouvements, lien vers la liste complète.
private struct ProjetMouvementsApercu: View {
    @Bindable var vm: ProjetViewModel
    @Binding var edition: ProjetEpargneView.EditionMouvement?

    private let limite = 5

    /// Prochains mouvements (à partir du mois courant), sinon les derniers.
    private var apercu: [ProjetMouvementEpargne] {
        let aVenir = vm.mouvements.filter { $0.mois >= .current }
        if !aVenir.isEmpty { return Array(aVenir.prefix(limite)) }
        return Array(vm.mouvements.suffix(limite))
    }

    private var aVenir: Bool { vm.mouvements.contains { $0.mois >= .current } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProjetTitreCarte(
                titre: "Mouvements",
                sousTitre: vm.mouvements.isEmpty ? "Soldes de départ et mouvements prévus" : (aVenir ? "Prochains mouvements prévus" : "Derniers mouvements")
            )
            .padding(.bottom, 12)

            ProjetBoutonsAjout(edition: $edition)
                .padding(.bottom, 4)

            if vm.mouvements.isEmpty {
                Text("Aucun mouvement. Ajoutez les soldes de départ de vos comptes pour lancer la projection.")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .padding(.top, 10)
            } else {
                ForEach(Array(apercu.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Divider().opacity(AppPolish.dividerSubtleOpacity * 4) }
                    Button { edition = .existant(m) } label: {
                        ProjetLigneMouvement(vm: vm, mouvement: m)
                    }
                    .buttonStyle(.plain)
                }

                NavigationLink {
                    ProjetMouvementsDetail(vm: vm)
                } label: {
                    HStack {
                        Text("Tous les mouvements")
                        Text("\(vm.mouvements.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AppDesign.accent.opacity(0.14)))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(AppDesign.accent)
                    .padding(.top, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(AppDesign.cardPadding)
        .appCard()
    }
}

private struct ProjetBoutonsAjout: View {
    @Binding var edition: ProjetEpargneView.EditionMouvement?

    var body: some View {
        HStack(spacing: 10) {
            Button {
                edition = .nouveau
            } label: {
                Label("Mouvement", systemImage: "plus")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            Button {
                edition = .depensePonctuelle
            } label: {
                Label("Dépense", systemImage: "minus")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .accessibilityLabel("Dépense ponctuelle")
        }
        .buttonStyle(.bordered)
        .font(.subheadline.weight(.medium))
    }
}

/// Liste complète des mouvements, groupée par année.
private struct ProjetMouvementsDetail: View {
    @Bindable var vm: ProjetViewModel
    @State private var edition: ProjetEpargneView.EditionMouvement?

    private var parAnnee: [(annee: Int, mouvements: [ProjetMouvementEpargne])] {
        Dictionary(grouping: vm.mouvements, by: { $0.mois.year })
            .map { ($0.key, $0.value) }
            .sorted { $0.annee < $1.annee }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: AppSpacing.section) {
                ProjetBoutonsAjout(edition: $edition)
                ForEach(parAnnee, id: \.annee) { groupe in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(String(groupe.annee))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(AppDesign.titleColor)
                            Spacer()
                            Text(soldeNet(groupe.mouvements))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(AppDesign.captionColor)
                        }
                        .padding(.bottom, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        ForEach(Array(groupe.mouvements.enumerated()), id: \.element.id) { i, m in
                            if i > 0 { Divider().opacity(AppPolish.dividerSubtleOpacity * 4) }
                            Button { edition = .existant(m) } label: {
                                ProjetLigneMouvement(vm: vm, mouvement: m, afficherAnnee: false)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(AppDesign.cardPadding)
                    .appCard()
                }
            }
            .padding(.horizontal, AppDesign.horizontalPadding)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(AppDesign.background.ignoresSafeArea())
        .navigationTitle("Mouvements")
        .appPageHeader()
        .animation(AppMotion.easeShort, value: vm.mouvements.count)
        .sheet(item: $edition) { e in
            ProjetEditionSheet(vm: vm, edition: e)
        }
    }

    private func soldeNet(_ ms: [ProjetMouvementEpargne]) -> String {
        let net = ms.reduce(0) { $0 + $1.montant }
        return "Net " + (net >= 0 ? "+" : "−") + vm.eur(abs(net))
    }
}

private struct ProjetEditionSheet: View {
    @Bindable var vm: ProjetViewModel
    let edition: ProjetEpargneView.EditionMouvement

    var body: some View {
        switch edition {
        case .nouveau:
            ProjetMouvementEditeur(vm: vm, mouvement: nil, depense: false)
        case .depensePonctuelle:
            ProjetMouvementEditeur(vm: vm, mouvement: nil, depense: true)
        case .existant(let m):
            ProjetMouvementEditeur(vm: vm, mouvement: m, depense: false)
        }
    }
}

// MARK: - Soldes réels (Enable Banking / Finary)

struct ProjetSoldesReelsCarte: View {
    @Bindable var vm: ProjetViewModel
    @Query private var accounts: [Account]
    @Query private var finary: [FinaryAccount]
    @State private var aAppliquer: ProjetSoldesReels.Proposition?
    @State private var aideVisible = false

    var body: some View {
        let propositions = vm.propositionsSoldesReels(accounts: accounts, finary: finary)
        if !propositions.isEmpty {
            let ecarts = propositions.filter { abs($0.ecart) >= 1 }.count
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    ProjetTitreCarte(
                        titre: "Soldes réels",
                        sousTitre: ecarts == 0 ? "Soldes de départ à jour" : "\(ecarts) solde\(ecarts > 1 ? "s" : "") de départ à mettre à jour"
                    )
                    Button {
                        withAnimation(AppMotion.easeShort) { aideVisible.toggle() }
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(AppDesign.captionColor)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Explication")
                }
                ForEach(Array(propositions.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Divider().opacity(AppPolish.dividerSubtleOpacity * 4) }
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.compte)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("\(p.source.nom) · \(p.source.origine)")
                                .font(.caption)
                                .foregroundStyle(AppDesign.captionColor)
                                .lineLimit(1)
                            if abs(p.ecart) >= 1 {
                                Text("Départ saisi \(vm.eur(p.soldeDepart))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(AppDesign.captionColor)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(vm.eur(p.soldeReel))
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(1)
                            .layoutPriority(1)
                        if abs(p.ecart) >= 1 {
                            Button("Utiliser") { aAppliquer = p }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(AppDesign.income)
                                .accessibilityLabel("À jour")
                        }
                    }
                    .foregroundStyle(AppDesign.titleColor)
                }
                if aideVisible {
                    Text("« Utiliser » remplace le solde de départ du compte (\(vm.projection.debut?.mois.libelle ?? "premier mois")) par le solde réel. Les mouvements prévus ensuite sont conservés.")
                        .font(.caption2)
                        .foregroundStyle(AppDesign.captionColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .padding(AppDesign.cardPadding)
            .appCard()
            .confirmationDialog(
                "Remplacer le solde de départ ?",
                isPresented: Binding(get: { aAppliquer != nil }, set: { if !$0 { aAppliquer = nil } }),
                titleVisibility: .visible,
                presenting: aAppliquer
            ) { p in
                Button("Utiliser \(vm.eur(p.soldeReel))") { vm.appliquer(p) }
            } message: { p in
                Text("\(p.compte) : \(vm.eur(p.soldeDepart)) → \(vm.eur(p.soldeReel)).")
            }
        }
    }
}

// MARK: - Édition d'un mouvement

struct ProjetMouvementEditeur: View {
    @Bindable var vm: ProjetViewModel
    let mouvement: ProjetMouvementEpargne?
    let depense: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var mois: YearMonth = .current
    @State private var compte: String = ProjetComptes.livretA
    @State private var montant: Double = 0
    @State private var retrait = false
    @State private var libelle = ""
    @State private var confirmerSuppression = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        ProjetChoixMois(titre: "Mois", mois: $mois)
                        HStack {
                            TextField("Compte", text: $compte)
                            Menu {
                                ForEach(vm.comptesConnus, id: \.self) { c in
                                    Button(c) { compte = c }
                                }
                            } label: {
                                Image(systemName: "chevron.up.chevron.down")
                            }
                            .accessibilityLabel("Choisir un compte")
                        }
                        Picker("Sens", selection: $retrait) {
                            Text("Versement").tag(false)
                            Text("Retrait").tag(true)
                        }
                        .pickerStyle(.segmented)
                        ProjetChampMontant(titre: "Montant", valeur: $montant)
                        TextField("Libellé", text: $libelle, axis: .vertical)
                    } footer: {
                        Text("Sur le PEE, un retrait est pris sur les versements les plus anciens. Un libellé contenant « achat » ou « apport » compte dans l'apport débloqué.")
                    }
                    if mouvement != nil {
                        Section {
                            Button("Supprimer le mouvement", role: .destructive) { confirmerSuppression = true }
                        }
                    }
                }
                .appRowBackground()
            }
            .appFormStyle()
            .navigationTitle(mouvement == nil ? (depense ? "Dépense ponctuelle" : "Nouveau mouvement") : "Modifier")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        let v = abs(montant)
                        vm.enregistrer(
                            .init(mois: mois, compte: compte, montant: retrait ? -v : v, libelle: libelle),
                            existant: mouvement
                        )
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(compte.trimmingCharacters(in: .whitespaces).isEmpty || montant == 0)
                }
            }
            .confirmationDialog("Supprimer ce mouvement ?", isPresented: $confirmerSuppression, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    if let mouvement { vm.supprimer(mouvement) }
                    dismiss()
                }
            }
            .onAppear {
                if let m = mouvement {
                    mois = m.mois
                    compte = m.compte
                    montant = abs(m.montant)
                    retrait = m.montant < 0
                    libelle = m.libelle
                } else {
                    mois = max(YearMonth.current, vm.projection.debut?.mois ?? .current)
                    compte = ProjetComptes.livretA
                    retrait = depense
                    libelle = depense ? "Dépense ponctuelle" : ""
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

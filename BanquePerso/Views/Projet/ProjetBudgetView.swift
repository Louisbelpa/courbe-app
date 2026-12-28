import SwiftUI
import Charts

struct ProjetBudgetView: View {
    @Bindable var vm: ProjetViewModel
    @State private var edition: EditionLigne?
    @State private var suppression: ProjetLigneBudget?
    /// Blocs dont la liste de postes est dépliée.
    @State private var deplies: Set<ProjetBloc>

    init(vm: ProjetViewModel, deplies: Set<ProjetBloc> = [.commun]) {
        self.vm = vm
        _deplies = State(initialValue: deplies)
    }

    enum EditionLigne: Identifiable {
        case nouvelle(ProjetBloc)
        case existante(ProjetLigneBudget)

        var id: String {
            switch self {
            case .nouvelle(let b): return "new-\(b.rawValue)"
            case .existante(let l): return l.id.uuidString
            }
        }
    }

    var body: some View {
        LazyVStack(spacing: AppSpacing.section) {
            ProjetBudgetResume(vm: vm)

            ForEach(ProjetBloc.allCases) { bloc in
                ProjetBudgetCarteBloc(
                    vm: vm,
                    bloc: bloc,
                    deplie: deplies.contains(bloc),
                    basculer: { basculer(bloc) },
                    ajouter: { edition = .nouvelle(bloc) },
                    modifier: { edition = .existante($0) },
                    supprimer: { suppression = $0 }
                )
            }

            ProjetDepensesCommunesCarte(vm: vm)
        }
        .animation(AppMotion.easeMedium, value: vm.parametres.scenario)
        .animation(AppMotion.easeMedium, value: vm.parametres.partage)
        .sheet(item: $edition) { e in
            switch e {
            case .nouvelle(let bloc):
                ProjetLigneEditeur(vm: vm, ligne: nil, blocInitial: bloc)
            case .existante(let l):
                ProjetLigneEditeur(vm: vm, ligne: l, blocInitial: l.bloc)
            }
        }
        .confirmationDialog(
            "Supprimer « \(suppression?.poste ?? "") » ?",
            isPresented: Binding(get: { suppression != nil }, set: { if !$0 { suppression = nil } }),
            titleVisibility: .visible,
            presenting: suppression
        ) { ligne in
            if vm.aUneJumelle(ligne) {
                Button("Supprimer des deux scénarios", role: .destructive) {
                    withAnimation(AppMotion.easeMedium) { vm.supprimer(ligne, deuxScenarios: true) }
                }
                Button("Supprimer de « \(ligne.scenario.libelle) » seulement", role: .destructive) {
                    withAnimation(AppMotion.easeMedium) { vm.supprimer(ligne, deuxScenarios: false) }
                }
            } else {
                Button("Supprimer", role: .destructive) {
                    withAnimation(AppMotion.easeMedium) { vm.supprimer(ligne, deuxScenarios: false) }
                }
            }
        }
    }

    private func basculer(_ bloc: ProjetBloc) {
        HapticService.selection()
        withAnimation(AppMotion.cardSpring) {
            if deplies.contains(bloc) { deplies.remove(bloc) } else { deplies.insert(bloc) }
        }
    }
}

// MARK: - Résumé (partage + une ligne par personne)

private struct ProjetBudgetResume: View {
    @Bindable var vm: ProjetViewModel

    var body: some View {
        let b = vm.budget
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Partage du commun")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                Spacer(minLength: 8)
                Text(vm.eur(b.commun) + " / mois")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ProjetCouleurs.commun)
                    .contentTransition(.numericText())
            }

            Picker("Partage du compte commun", selection: $vm.parametres.partage) {
                ForEach(ProjetPartage.allCases) { Text($0.libelle).tag($0) }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: vm.parametres.partage)

            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Color.clear
                        .gridCellUnsizedAxes([.horizontal, .vertical])
                        .gridColumnAlignment(.leading)
                    entete("Revenus")
                    entete("Dépenses")
                    entete("Reste")
                }
                Divider()
                    .opacity(AppPolish.dividerSubtleOpacity * 4)
                    .gridCellUnsizedAxes(.horizontal)
                ForEach([ProjetBloc.personne1, .personne2]) { p in
                    let depenses = b.sortiesPerso(p) + b.versementCommun(p)
                    let reste = b.resteAVivre(p)
                    GridRow {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(vm.nom(p))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(AppDesign.titleColor)
                                .lineLimit(1)
                            Text("Commun " + ProjetFormat.pourcent(quote(p, b)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(AppDesign.captionColor)
                                .lineLimit(1)
                                .contentTransition(.numericText())
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        montant(vm.eur(b.entrees(p)), couleur: AppDesign.bodyColor)
                        montant(vm.eur(depenses), couleur: AppDesign.bodyColor)
                        montant(vm.eur(reste), couleur: reste >= 0 ? AppDesign.income : AppDesign.brickRed, gras: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(vm.nom(p))
                    .accessibilityValue("Revenus \(vm.eur(b.entrees(p))), dépenses \(vm.eur(depenses)), reste à vivre \(vm.eur(reste))")
                }
            }

            Text(vm.parametres.partage == .egal
                 ? "Chacun verse la moitié des dépenses communes."
                 : "Chacun verse au prorata de ses revenus.")
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
        }
        .padding(AppDesign.cardPadding)
        .appCard()
    }

    private func quote(_ p: ProjetBloc, _ b: ProjetBudgetResultat) -> Double {
        p == .personne1 ? b.quotePersonne1 : 1 - b.quotePersonne1
    }

    private func entete(_ t: String) -> some View {
        Text(t)
            .font(.caption2.weight(.medium))
            .foregroundStyle(AppDesign.captionColor)
            .lineLimit(1)
            .frame(minWidth: 62, alignment: .trailing)
    }

    private func montant(_ t: String, couleur: Color, gras: Bool = false) -> some View {
        Text(t)
            .font(.footnote.weight(gras ? .bold : .medium).monospacedDigit())
            .foregroundStyle(couleur)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .contentTransition(.numericText())
            .frame(minWidth: 62, alignment: .trailing)
    }
}

// MARK: - Carte d'un bloc (repliable)

private struct ProjetBudgetCarteBloc: View {
    @Bindable var vm: ProjetViewModel
    let bloc: ProjetBloc
    let deplie: Bool
    let basculer: () -> Void
    let ajouter: () -> Void
    let modifier: (ProjetLigneBudget) -> Void
    let supprimer: (ProjetLigneBudget) -> Void

    /// Lignes avec une identité stable d'un scénario à l'autre (sens + poste) :
    /// une même ligne présente dans les deux scénarios ne disparaît pas au changement,
    /// seul son montant s'anime — pas de saut de mise en page.
    private var lignes: [(cle: String, ligne: ProjetLigneBudget)] {
        var vus: [String: Int] = [:]
        return vm.lignes(bloc: bloc).map { l in
            let base = l.sens.rawValue + "|" + ProjetTexte.normaliser(l.poste)
            let n = vus[base, default: 0]
            vus[base] = n + 1
            return (base + "|\(n)", l)
        }
    }

    private var valeurCle: Double {
        bloc == .commun ? vm.budget.commun : vm.budget.resteAVivre(bloc)
    }

    private var couleurCle: Color {
        if bloc == .commun { return ProjetCouleurs.commun }
        return valeurCle >= 0 ? AppDesign.income : AppDesign.brickRed
    }

    var body: some View {
        let items = lignes
        VStack(alignment: .leading, spacing: 0) {
            entete(nombre: items.count)

            if deplie {
                VStack(alignment: .leading, spacing: 0) {
                    if items.isEmpty {
                        Text("Aucun poste pour l'instant.")
                            .font(.footnote)
                            .foregroundStyle(AppDesign.captionColor)
                            .padding(.vertical, 12)
                    }
                    let entrees = items.filter { $0.ligne.sens == .entree }
                    let sorties = items.filter { $0.ligne.sens == .sortie }
                    if bloc.estPersonne && !entrees.isEmpty {
                        sousTitre("Entrées")
                        ForEach(entrees, id: \.cle) { ligneBouton($0.ligne) }
                    }
                    if bloc.estPersonne {
                        sousTitre("Sorties")
                    }
                    ForEach(sorties, id: \.cle) { ligneBouton($0.ligne) }
                    if bloc.estPersonne {
                        ProjetBudgetLigne(
                            poste: "Versement au commun",
                            montant: vm.eur(vm.budget.versementCommun(bloc)),
                            sens: .sortie,
                            automatique: true
                        )
                        .accessibilityHint("Calculé automatiquement selon le partage")
                    }

                    Button(action: ajouter) {
                        Label("Ajouter un poste", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppDesign.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ajouter un poste à \(vm.nom(bloc))")
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .padding(AppDesign.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .appCard()
    }

    private func entete(nombre: Int) -> some View {
        Button(action: basculer) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.nom(bloc))
                        .font(.headline)
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(1)
                    Text(nombre == 0 ? "Aucun poste" : "\(nombre) poste\(nombre > 1 ? "s" : "")")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(vm.eur(valeurCle))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(couleurCle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .contentTransition(.numericText())
                    Text(bloc == .commun ? "Dépenses / mois" : "Reste à vivre")
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                }
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppDesign.captionColor)
                    .rotationEffect(.degrees(deplie ? 0 : -90))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(vm.nom(bloc))
        .accessibilityValue("\(bloc == .commun ? "Dépenses" : "Reste à vivre") \(vm.eur(valeurCle)), \(nombre) postes")
        .accessibilityHint(deplie ? "Replier la liste" : "Déplier la liste")
        .accessibilityAddTraits(.isButton)
    }

    private func sousTitre(_ t: String) -> some View {
        Text(t.uppercased())
            .font(AppTypography.metricLabel.weight(.medium))
            .tracking(AppTypography.metricLabelTracking * 0.5)
            .foregroundStyle(AppDesign.captionColor)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func ligneBouton(_ l: ProjetLigneBudget) -> some View {
        Button { modifier(l) } label: {
            ProjetBudgetLigne(poste: l.poste, montant: vm.eur(l.montant), sens: l.sens, nul: l.montant == 0)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { modifier(l) } label: { Label("Modifier", systemImage: "pencil") }
            Button(role: .destructive) { supprimer(l) } label: { Label("Supprimer", systemImage: "trash") }
        }
        .accessibilityHint("Modifier la ligne")
        .accessibilityAction(named: "Supprimer") { supprimer(l) }
    }
}

// MARK: - Ligne de poste

private struct ProjetBudgetLigne: View {
    let poste: String
    let montant: String
    let sens: ProjetSens
    var automatique = false
    var nul = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if automatique {
                Image(systemName: "lock.fill")
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
                    .accessibilityHidden(true)
            }
            Text(poste)
                .font(AppTypography.rowTitle)
                .foregroundStyle(automatique ? AppDesign.captionColor : AppDesign.titleColor)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 12)
            Text((sens == .entree ? "+" : "") + montant)
                .font(AppTypography.rowAmount.weight(.semibold).monospacedDigit())
                .foregroundStyle(couleur)
                .lineLimit(1)
                .layoutPriority(1)
                .contentTransition(.numericText())
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppDesign.captionColor.opacity(AppPolish.dividerSubtleOpacity * 1.5))
                .frame(height: 0.5)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(poste)
        .accessibilityValue((sens == .entree ? "Entrée " : "Sortie ") + montant)
    }

    private var couleur: Color {
        if sens == .entree { return AppDesign.income }
        if automatique || nul { return AppDesign.captionColor }
        return AppDesign.bodyColor
    }
}

// MARK: - Graphique des dépenses communes

struct ProjetDepensesCommunesCarte: View {
    @Bindable var vm: ProjetViewModel
    @State private var selection: String?

    private static let autres = "Autres"
    private static let maxBarres = 6
    private static let hauteurBarre: CGFloat = 42

    private struct Poste: Identifiable, Equatable {
        let poste: String
        let montant: Double
        /// Détail des postes regroupés dans « Autres ».
        var detail: [ProjetPosteMontant] = []
        var id: String { poste }
    }

    /// Postes triés, les plus petits regroupés en « Autres » au-delà de 6 barres :
    /// nombre de barres borné, donc hauteur du graphique stable.
    private var postes: [Poste] {
        let tous = vm.lignes(bloc: .commun)
            .filter { $0.sens == .sortie && $0.montant > 0 }
            .map { ProjetPosteMontant(poste: $0.poste, montant: $0.montant) }
            .sorted { $0.montant > $1.montant }
        guard tous.count > Self.maxBarres else {
            return tous.map { Poste(poste: $0.poste, montant: $0.montant) }
        }
        let tete = tous.prefix(Self.maxBarres - 1).map { Poste(poste: $0.poste, montant: $0.montant) }
        let reste = Array(tous.dropFirst(Self.maxBarres - 1))
        return tete + [Poste(poste: Self.autres, montant: reste.reduce(0) { $0 + $1.montant }, detail: reste)]
    }

    private var total: Double { vm.budget.commun }

    var body: some View {
        let donnees = postes
        let maxi = donnees.first?.montant ?? 1
        VStack(alignment: .leading, spacing: AppSpacing.titleToContent) {
            ProjetTitreCarte(titre: "Dépenses communes", sousTitre: "Touchez une barre pour le détail")

            if donnees.isEmpty {
                Text("Aucune dépense commune.")
                    .font(.footnote)
                    .foregroundStyle(AppDesign.captionColor)
                    .frame(maxWidth: .infinity, minHeight: Self.hauteurBarre * 2)
            } else {
                Chart(donnees) { p in
                    BarMark(
                        x: .value("Montant", p.montant),
                        y: .value("Poste", p.poste),
                        height: .fixed(10)
                    )
                    .clipShape(Capsule())
                    .foregroundStyle(couleur(p))
                    .opacity(selection == nil || selection == p.poste ? 1 : 0.35)
                    .annotation(position: .top, alignment: .leading, spacing: 4) {
                        Text(p.poste)
                            .font(.caption)
                            .foregroundStyle(AppDesign.bodyColor)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .annotation(position: .trailing, alignment: .center, spacing: 6) {
                        Text(vm.eur(p.montant))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(selection == p.poste ? AppDesign.titleColor : AppDesign.captionColor)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .accessibilityLabel(p.poste)
                    .accessibilityValue("\(vm.eur(p.montant)), \(ProjetFormat.pourcent(part(p)))")
                }
                .chartXScale(domain: 0...(maxi * 1.32))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture { point in
                                guard let plot = proxy.plotFrame else { return }
                                let y = point.y - geo[plot].origin.y
                                let touche: String? = proxy.value(atY: y, as: String.self)
                                HapticService.selection()
                                withAnimation(AppMotion.easeShort) {
                                    selection = (touche == selection) ? nil : touche
                                }
                            }
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: alignementBulle(donnees)) {
                    if let sel = selection, let p = donnees.first(where: { $0.poste == sel }) {
                        bulle(p)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: CGFloat(donnees.count) * Self.hauteurBarre)
                .padding(.top, 4)
                .animation(AppMotion.easeMedium, value: donnees)
            }
        }
        .padding(AppDesign.cardPadding)
        .appCard()
        .onChange(of: vm.parametres.scenario) { _, _ in selection = nil }
    }

    private func part(_ p: Poste) -> Double { total > 0 ? p.montant / total : 0 }

    private func couleur(_ p: Poste) -> Color {
        p.poste == Self.autres ? AppDesign.captionColor.opacity(0.6) : ProjetCouleurs.commun
    }

    /// Bulle à l'opposé de la barre touchée : elle ne la masque pas et ne pousse rien.
    private func alignementBulle(_ donnees: [Poste]) -> Alignment {
        guard let sel = selection, let i = donnees.firstIndex(where: { $0.poste == sel }) else { return .topTrailing }
        return Double(i) < Double(donnees.count) / 2 ? .bottomTrailing : .topTrailing
    }

    private func bulle(_ p: Poste) -> some View {
        var lignes: [(libelle: String, valeur: String, couleur: Color?)] = [
            ("Part du commun", ProjetFormat.pourcent(part(p)), nil),
            ("\(vm.nom(.personne1))", vm.eur(p.montant * vm.budget.quotePersonne1), nil),
            ("\(vm.nom(.personne2))", vm.eur(p.montant * (1 - vm.budget.quotePersonne1)), nil),
        ]
        for d in p.detail.prefix(4) {
            lignes.append((d.poste, vm.eur(d.montant), couleur(p)))
        }
        if p.detail.count > 4 {
            lignes.append(("+ \(p.detail.count - 4) autres", "", nil))
        }
        return ProjetInfoBulle(titre: "\(p.poste) · \(vm.eur(p.montant))", lignes: lignes)
    }
}

private struct ProjetPosteMontant: Equatable {
    let poste: String
    let montant: Double
}

// MARK: - Édition d'une ligne

struct ProjetLigneEditeur: View {
    @Bindable var vm: ProjetViewModel
    let ligne: ProjetLigneBudget?
    let blocInitial: ProjetBloc

    @Environment(\.dismiss) private var dismiss
    @State private var brouillon = ProjetViewModel.BrouillonLigne()
    @State private var confirmerSuppression = false
    @FocusState private var focusPoste: Bool

    private var posteValide: Bool {
        !brouillon.poste.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("Poste (ex. Électricité)", text: $brouillon.poste)
                            .focused($focusPoste)
                            .submitLabel(.done)
                        ProjetChampMontant(titre: "Montant / mois", valeur: $brouillon.montant)
                        Picker("Sens", selection: $brouillon.sens) {
                            ForEach(ProjetSens.allCases) { Text($0.libelle).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .listRowSeparator(.hidden)
                    }
                    Section {
                        Picker("Compte", selection: $brouillon.bloc) {
                            ForEach(ProjetBloc.allCases) { Text(vm.nom($0)).tag($0) }
                        }
                        Toggle("Pour les deux scénarios", isOn: $brouillon.deuxScenarios)
                    } footer: {
                        Text("Applique aussi la modification à la même ligne du scénario « \(autreScenario.libelle) ».")
                    }
                    if ligne != nil {
                        Section {
                            Button("Supprimer la ligne", role: .destructive) {
                                confirmerSuppression = true
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .appRowBackground()
            }
            .appFormStyle()
            .navigationTitle(ligne == nil ? "Nouveau poste" : "Modifier le poste")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        vm.enregistrer(brouillon, existante: ligne)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!posteValide)
                }
            }
            .confirmationDialog("Supprimer « \(brouillon.poste) » ?", isPresented: $confirmerSuppression, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) {
                    if let ligne { vm.supprimer(ligne, deuxScenarios: brouillon.deuxScenarios) }
                    dismiss()
                }
            } message: {
                Text(brouillon.deuxScenarios ? "La ligne sera supprimée des deux scénarios." : "La ligne sera supprimée du scénario « \(vm.parametres.scenario.libelle) ».")
            }
            .onAppear {
                if let ligne {
                    brouillon = .init(bloc: ligne.bloc, sens: ligne.sens, poste: ligne.poste, montant: ligne.montant,
                                      deuxScenarios: vm.aUneJumelle(ligne))
                } else {
                    brouillon = .init(bloc: blocInitial, sens: .sortie, poste: "", montant: 0, deuxScenarios: true)
                    focusPoste = true
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var autreScenario: ProjetScenario {
        (ligne?.scenario ?? vm.parametres.scenario) == .sansEnfant ? .avecEnfant : .sansEnfant
    }
}

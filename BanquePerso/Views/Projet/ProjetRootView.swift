import SwiftUI
import SwiftData

/// Point d'entrée du module « Projet immo & épargne » (poussé dans une NavigationStack).
struct ProjetRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(ProfileManager.self) private var profileManager
    @State private var vm: ProjetViewModel?
    @Environment(ProfilePreferences.self) private var prefs
    /// Profil propriétaire du conteneur (par défaut : profil actif).
    var profileId: UUID? = nil

    /// Chiffre principal de la section, dans l'en-tête coloré. Les simulateurs gardent le leur : il suit la saisie.
    private var entete: (reading: CurveReading, valeurs: [Double])? {
        guard let vm else { return nil }
        let projection = vm.projection
        switch vm.section {
        case .ensemble, .epargne:
            return (
                CurveReading(
                    label: "Disponible en \(vm.parametres.horizon.libelle)",
                    value: ProjetFormat.euros(projection.disponibleHorizon),
                    figures: [
                        CurveFigure(label: "Aujourd’hui", value: ProjetFormat.euros(vm.etatAujourdhui?.disponible ?? 0)),
                        CurveFigure(label: "Avec le bloqué", value: ProjetFormat.euros(projection.totalHorizon))
                    ]
                ),
                projection.mois.map(\.disponible)
            )
        case .budget:
            let personnes = [ProjetBloc.personne1, .personne2]
            return (
                CurveReading(
                    label: "Reste à vivre à deux",
                    value: ProjetFormat.euros(personnes.reduce(0) { $0 + vm.budget.resteAVivre($1) }),
                    figures: personnes.map { CurveFigure(label: vm.nom($0), value: ProjetFormat.euros(vm.budget.resteAVivre($0))) }
                ),
                []
            )
        case .credit, .locatif, .aFaire:
            return nil
        }
    }

    var body: some View {
        Group {
            if let vm {
                ProjetContenuView(vm: vm)
                    .transition(.opacity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .animation(AppMotion.subtleFade, value: vm == nil)
        .background(AppDesign.background.ignoresSafeArea())
        .navigationTitle("Projet immo")
        .appPageHeader(entete?.reading, values: entete?.valeurs ?? [], isMasked: prefs.maskAmounts)
        .task {
            if vm == nil {
                vm = ProjetViewModel(context: modelContext, profileId: profileId ?? profileManager.activeProfile.id)
                #if DEBUG
                // Captures d'écran automatiques : ouvrir directement une section.
                let sections = ProjetViewModel.Section.allCases
                let wanted = UserDefaults.standard.integer(forKey: "courbeOnglet")
                if sections.indices.contains(wanted) { vm?.section = sections[wanted] }
                #endif
            }
        }
    }
}

private struct ProjetContenuView: View {
    @Bindable var vm: ProjetViewModel
    @Environment(ProfilePreferences.self) private var prefs
    @State private var showReglages = false

    private static let haut = "projet.haut"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.section) {
                    reglagesGlobaux
                        .id(Self.haut)

                    // L'ancienne section est retirée immédiatement (pas de mise en page des deux
                    // pendant le fondu) ; seule la nouvelle apparaît en fondu.
                    contenuSection
                        .id(vm.section)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(AppMotion.easeShort),
                            removal: .identity
                        ))
                }
                .padding(.horizontal, AppDesign.horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            // Sélecteur épinglé : toujours accessible, le contenu défile dessous.
            .safeAreaInset(edge: .top, spacing: 0) {
                if CurveDesign.isActive {
                    CurveTabs(options: ProjetViewModel.Section.allCases.map { ($0, $0.titre) }, selection: $vm.section)
                        // `CurveTabs` déborde de la marge des cartes, absente ici.
                        .padding(.horizontal, CurvePalette.cardMargin)
                } else {
                    ProjetSelecteurSection(selection: $vm.section)
                        .padding(.vertical, 8)
                        .background(AppDesign.background)
                        .overlay(alignment: .bottom) {
                            Divider().opacity(0.4)
                        }
                }
            }
            .onChange(of: vm.section) { _, _ in
                // Nouvelle section affichée depuis son début, sans animation de défilement.
                var t = SwiftUI.Transaction()
                t.disablesAnimations = true
                withTransaction(t) { proxy.scrollTo(Self.haut, anchor: .top) }
            }
        }
        .toolbar {
            AppToolbarItem(placement: .topBarTrailing) {
                Button {
                    showReglages = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("Réglages du projet")
            }
        }
        .sheet(isPresented: $showReglages) {
            ProjetReglagesSheet(vm: vm)
        }
        .onAppear { vm.masquer = prefs.maskAmounts }
        .onChange(of: prefs.maskAmounts) { _, v in vm.masquer = v }
    }

    @ViewBuilder
    private var contenuSection: some View {
        switch vm.section {
        case .ensemble: ProjetVueEnsembleView(vm: vm)
        case .budget: ProjetBudgetView(vm: vm)
        case .epargne: ProjetEpargneView(vm: vm)
        case .credit: ProjetCreditView(vm: vm)
        case .locatif: ProjetLocatifView(vm: vm)
        case .aFaire: ProjetAFaireView(vm: vm)
        }
    }

    /// Scénario et rendement, partagés par tout le module : deux pastilles sur une ligne.
    private var reglagesGlobaux: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pastillesReglages }
            VStack(alignment: .leading, spacing: 8) { pastillesReglages }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var pastillesReglages: some View {
        ProjetMenuPastille(
            titre: "Scénario", icone: "person.2.fill",
            selection: $vm.parametres.scenario, options: ProjetScenario.allCases,
            libelle: { $0.libelle }
        )
        ProjetMenuPastille(
            titre: "Rendement", icone: "chart.line.uptrend.xyaxis",
            selection: $vm.parametres.rendement, options: ProjetRendement.allCases,
            libelle: { "Rendement " + $0.libelle.lowercased() }
        )
    }
}

// MARK: - Réglages du module

struct ProjetReglagesSheet: View {
    @Bindable var vm: ProjetViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var brouillon = ProjetParametres()
    @State private var confirmerReinit = false

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section("Prénoms") {
                        TextField("Personne 1", text: $brouillon.nomPersonne1)
                        TextField("Personne 2", text: $brouillon.nomPersonne2)
                    }
                    Section {
                        ProjetChampMontant(titre: "Plafond Livret A", valeur: $brouillon.plafondLivretA, decimales: 0)
                        ProjetChoixMois(titre: "Début de l'épargne", mois: $brouillon.epargneDebut)
                        ProjetChoixMois(titre: "Date du solde PEE", mois: $brouillon.peeDateInitiale)
                    } header: {
                        Text("Épargne")
                    } footer: {
                        Text("Le solde de départ du PEE est considéré comme versé à cette date : il se libère 5 ans plus tard.")
                    }
                    Section {
                        Button("Tout réinitialiser", role: .destructive) {
                            confirmerReinit = true
                        }
                    } footer: {
                        Text("Remplace le budget, les mouvements, la checklist et les réglages du module par des chiffres d’exemple.")
                    }
                }
                .appRowBackground()
            }
            .appFormStyle()
            .navigationTitle("Réglages du projet")
            .appPageHeader()
            .toolbar {
                AppToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                AppToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        vm.parametres = brouillon
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { brouillon = vm.parametres }
            .confirmationDialog("Tout réinitialiser ?", isPresented: $confirmerReinit, titleVisibility: .visible) {
                Button("Réinitialiser", role: .destructive) {
                    vm.reinitialiser()
                    dismiss()
                }
            } message: {
                Text("Vos modifications du budget, des mouvements et de la checklist seront perdues.")
            }
        }
    }
}

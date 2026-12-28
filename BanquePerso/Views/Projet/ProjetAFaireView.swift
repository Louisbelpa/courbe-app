import SwiftUI

struct ProjetAFaireView: View {
    @Bindable var vm: ProjetViewModel
    @State private var rappels: Bool
    /// Périodes dépliées. Par défaut : la période courante (première avec des tâches restantes).
    @State private var ouvertes: Set<String>

    init(vm: ProjetViewModel) {
        self.vm = vm
        _rappels = State(initialValue: ProjetNotifications.estActive(profileId: vm.profileId))
        _ouvertes = State(initialValue: Self.periodeCourante(vm.tachesParPeriode).map { [$0] } ?? [])
    }

    /// Première période datée qui contient encore des tâches ; à défaut, la première non terminée.
    private static func periodeCourante(_ groupes: [(periode: String, taches: [ProjetTache])]) -> String? {
        let restantes = groupes.filter { $0.taches.contains { !$0.faite } }
        return (restantes.first { ProjetNotifications.dateDebut(periode: $0.periode) != nil } ?? restantes.first)?.periode
    }

    var body: some View {
        let groupes = vm.tachesParPeriode
        let courante = Self.periodeCourante(groupes)
        LazyVStack(spacing: AppSpacing.section) {
            entete(courante: courante)
            ForEach(groupes, id: \.periode) { groupe in
                AFairePeriode(
                    titre: groupe.periode,
                    taches: groupe.taches,
                    enCours: groupe.periode == courante,
                    ouvert: Binding(
                        get: { ouvertes.contains(groupe.periode) },
                        set: { o in
                            if o { ouvertes.insert(groupe.periode) } else { ouvertes.remove(groupe.periode) }
                        }
                    ),
                    basculer: { t in withAnimation(AppMotion.easeShort) { vm.basculer(t) } }
                )
            }
        }
        .onChange(of: rappels) { _, actif in
            ProjetNotifications.definir(active: actif, taches: vm.taches, profileId: vm.profileId)
        }
    }

    // MARK: En-tête compact

    private func entete(courante: String?) -> some View {
        let total = vm.taches.count
        let faites = vm.taches.filter(\.faite).count
        return HStack(spacing: 14) {
            AFaireAnneau(progression: vm.progressionTaches)
                .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(faites) sur \(total) faites")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AppDesign.titleColor)
                    .contentTransition(.numericText())
                Text(courante.map { "En cours : \($0)" } ?? "Tout est fait")
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(isOn: $rappels) {
                Image(systemName: rappels ? "bell.fill" : "bell.slash")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 20)
            }
            .toggleStyle(.button)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(rappels ? AppDesign.accent : AppDesign.captionColor)
            .accessibilityLabel("Rappels au début de chaque période")
            .accessibilityValue(rappels ? "activés" : "désactivés")
            .sensoryFeedback(.selection, trigger: rappels)
        }
        .padding(16)
        .appCard()
        .animation(AppMotion.easeShort, value: faites)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Composants privés

/// Anneau de progression globale.
private struct AFaireAnneau: View {
    let progression: Double

    var body: some View {
        ZStack {
            Circle().stroke(AppDesign.emerald.opacity(0.15), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(0.001, min(progression, 1)))
                .stroke(AppDesign.emerald, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((min(max(progression, 0), 1) * 100).rounded())) %")
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(AppDesign.titleColor)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .padding(4)
        }
        .animation(AppMotion.cardSpring, value: progression)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Avancement")
        .accessibilityValue(ProjetFormat.pourcent(progression))
    }
}

/// Carte d'une période, repliable.
private struct AFairePeriode: View {
    let titre: String
    let taches: [ProjetTache]
    let enCours: Bool
    @Binding var ouvert: Bool
    let basculer: (ProjetTache) -> Void

    var body: some View {
        let faites = taches.filter(\.faite).count
        let terminee = faites == taches.count
        VStack(alignment: .leading, spacing: 0) {
            Button {
                HapticService.selection()
                withAnimation(AppMotion.cardSpring) { ouvert.toggle() }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(titre)
                            .font(.headline)
                            .foregroundStyle(terminee ? AppDesign.captionColor : AppDesign.titleColor)
                            .fixedSize(horizontal: false, vertical: true)
                        if !terminee {
                            HStack(spacing: 8) {
                              // Mini barre de progression de la période.
                              GeometryReader { geo in
                                  ZStack(alignment: .leading) {
                                      Capsule().fill(AppDesign.captionColor.opacity(0.15))
                                      Capsule().fill(AppDesign.emerald)
                                          .frame(width: geo.size.width * Double(faites) / Double(max(taches.count, 1)))
                                  }
                              }
                              .frame(width: 80, height: 4)
                              .accessibilityHidden(true)
                              if enCours {
                                  Text("En cours")
                                      .font(.caption2.weight(.semibold))
                                      .foregroundStyle(AppDesign.accent)
                                      .padding(.horizontal, 7)
                                      .padding(.vertical, 2)
                                      .background(AppDesign.accent.opacity(0.14), in: Capsule())
                              }
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    if terminee {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(AppDesign.emerald)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Text("\(faites)/\(taches.count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(AppDesign.captionColor)
                            .contentTransition(.numericText())
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppDesign.captionColor)
                        .rotationEffect(.degrees(ouvert ? 180 : 0))
                }
                .padding(.horizontal, AppDesign.cardPadding)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(faites) sur \(taches.count) faites, \(ouvert ? "déplié" : "replié")")
            .accessibilityHint(ouvert ? "Replie la période" : "Déplie la période")

            if ouvert {
                VStack(spacing: 0) {
                    ForEach(taches) { t in
                        Divider().padding(.leading, AppDesign.cardPadding + 34)
                        AFaireLigne(tache: t) { basculer(t) }
                    }
                }
                .padding(.bottom, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
        .appCard()
        .animation(AppMotion.easeShort, value: faites)
    }
}

/// Ligne de tâche cochable.
private struct AFaireLigne: View {
    let tache: ProjetTache
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(tache.faite ? AppDesign.emerald : AppDesign.captionColor.opacity(0.6), lineWidth: 1.5)
                    Circle()
                        .fill(AppDesign.emerald)
                        .scaleEffect(tache.faite ? 1 : 0.2)
                        .opacity(tache.faite ? 1 : 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .scaleEffect(tache.faite ? 1 : 0.4)
                        .opacity(tache.faite ? 1 : 0)
                }
                .frame(width: 22, height: 22)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: tache.faite)

                Text(ProjetTexte.insecable(tache.texte))
                    .font(.subheadline)
                    .strikethrough(tache.faite, color: AppDesign.captionColor)
                    .foregroundStyle(tache.faite ? AppDesign.captionColor : AppDesign.titleColor)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 1)
            }
            .padding(.horizontal, AppDesign.cardPadding)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: tache.faite)
        .accessibilityLabel(tache.texte)
        .accessibilityValue(tache.faite ? "faite" : "à faire")
        .accessibilityAddTraits(tache.faite ? [.isButton, .isSelected] : .isButton)
    }
}

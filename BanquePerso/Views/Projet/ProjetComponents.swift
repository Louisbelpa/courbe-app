import SwiftUI

// MARK: - Couleurs du module

enum ProjetCouleurs {
    static let commun = AppDesign.settingsBlue
    static var epargne: Color { AppDesign.income }
    static let perso = AppDesign.settingsMauve
    static let reste = AppDesign.warmGold
    static let appart = AppDesign.settingsPurple

    private static var palette: [Color] { [
        AppDesign.income, AppDesign.settingsBlue, AppDesign.warmGold, AppDesign.settingsPurple,
        AppDesign.settingsTeal, AppDesign.orange, AppDesign.settingsSalmon, AppDesign.settingsCyan,
    ] }

    /// Couleur stable par compte d'épargne.
    static func compte(_ nom: String, parmi comptes: [String]) -> Color {
        if nom == ProjetComptes.groupeBloque { return AppDesign.orange }
        let i = comptes.firstIndex(of: nom) ?? abs(nom.hashValue)
        return palette[i % palette.count]
    }
}

// MARK: - Carte métrique

struct ProjetCarteMetrique: View {
    let titre: String
    let valeur: String
    var detail: String? = nil
    var couleur: Color = AppDesign.titleColor
    var icone: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let icone {
                    Image(systemName: icone)
                        .font(.caption)
                        .foregroundStyle(AppDesign.accent)
                }
                Text(titre.uppercased())
                    .font(AppTypography.metricLabel)
                    .fontWeight(.medium)
                    .tracking(AppTypography.metricLabelTracking * 0.5)
                    .foregroundStyle(AppDesign.captionColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(valeur)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(couleur)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(AppDesign.bodyColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // maxHeight infini : toutes les cartes d'une même ligne de grille ont la même hauteur.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .appCard()
        .accessibilityElement(children: .combine)
    }
}

/// Grille 2 colonnes de cartes métriques.
struct ProjetGrille<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            content
        }
    }
}

// MARK: - En-tête de carte

struct ProjetTitreCarte: View {
    let titre: String
    var sousTitre: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre)
                .font(.headline)
                .foregroundStyle(AppDesign.titleColor)
            if let sousTitre {
                Text(sousTitre)
                    .font(.caption)
                    .foregroundStyle(AppDesign.captionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Info-bulle de graphique

struct ProjetInfoBulle: View {
    let titre: String
    let lignes: [(libelle: String, valeur: String, couleur: Color?)]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titre)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppDesign.titleColor)
                .lineLimit(1)
            ForEach(Array(lignes.enumerated()), id: \.offset) { _, l in
                HStack(spacing: 6) {
                    if let c = l.couleur {
                        Circle().fill(c).frame(width: 7, height: 7)
                    }
                    Text(l.libelle)
                        .font(.caption2)
                        .foregroundStyle(AppDesign.bodyColor)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(l.valeur)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppDesign.titleColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(10)
        .frame(minWidth: 160, maxWidth: 240)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous)
                .fill(AppDesign.cardBackground)
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppDesign.mediumCornerRadius, style: .continuous)
                .strokeBorder(AppDesign.captionColor.opacity(0.15))
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Saisie

/// Champ montant (€) au format français.
struct ProjetChampMontant: View {
    let titre: String
    @Binding var valeur: Double
    var suffixe: String = "€"
    var decimales: Int = 2

    var body: some View {
        HStack {
            Text(titre)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            TextField(titre, value: $valeur, format: .number.precision(.fractionLength(0...decimales)).locale(Locale(identifier: "fr_FR")))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
                .monospacedDigit()
            Text(suffixe)
                .foregroundStyle(AppDesign.captionColor)
        }
    }
}

/// Sélecteur de mois (mois + année).
struct ProjetChoixMois: View {
    let titre: String
    @Binding var mois: YearMonth
    var annees: ClosedRange<Int> = 2024...2040

    private static let nomsMois: [String] = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        return f.standaloneMonthSymbols
    }()

    var body: some View {
        HStack {
            Text(titre)
                .foregroundStyle(AppDesign.titleColor)
            Spacer()
            Menu {
                Picker("Mois", selection: Binding(get: { mois.month }, set: { mois = YearMonth(mois.year, $0) })) {
                    ForEach(1...12, id: \.self) { Text(Self.nomsMois[$0 - 1]).tag($0) }
                }
            } label: {
                Text(Self.nomsMois[mois.month - 1])
            }
            Menu {
                Picker("Année", selection: Binding(get: { mois.year }, set: { mois = YearMonth($0, mois.month) })) {
                    ForEach(annees, id: \.self) { Text(String($0)).tag($0) }
                }
            } label: {
                Text(String(mois.year)).monospacedDigit()
            }
        }
    }
}

// MARK: - Sélecteur de section (pastilles défilantes)

struct ProjetSelecteurSection: View {
    @Binding var selection: ProjetViewModel.Section
    @Namespace private var ns

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(ProjetViewModel.Section.allCases) { s in
                        pastille(s)
                    }
                }
                .padding(4)
                .background(
                    Capsule().fill(AppDesign.captionColor.opacity(AppPolish.pillStripBackgroundOpacity))
                )
                .padding(.horizontal, AppDesign.horizontalPadding)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, s in
                withAnimation(AppMotion.easeShort) { proxy.scrollTo(s, anchor: .center) }
            }
        }
    }

    private func pastille(_ s: ProjetViewModel.Section) -> some View {
        let actif = selection == s
        return Button {
            guard !actif else { return }
            HapticService.selection()
            withAnimation(AppMotion.pillSpring) { selection = s }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: s.icone)
                    .font(.caption.weight(.semibold))
                Text(s.titre)
                    .font(.subheadline.weight(actif ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .foregroundStyle(actif ? Color.white : AppDesign.bodyColor)
            .background {
                if actif {
                    Capsule().fill(AppDesign.accentFill).matchedGeometryEffect(id: "pill", in: ns)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.titre)
        .accessibilityAddTraits(actif ? .isSelected : [])
        .id(s)
    }
}

// MARK: - Menu pastille (réglage compact)

/// Pastille compacte ouvrant un menu de choix (ex. scénario, rendement).
/// Affiche la valeur courante ; `titre` sert d'en-tête du menu et d'étiquette d'accessibilité.
struct ProjetMenuPastille<Valeur: Hashable>: View {
    let titre: String
    let icone: String
    @Binding var selection: Valeur
    let options: [Valeur]
    let libelle: (Valeur) -> String

    var body: some View {
        Menu {
            Picker(titre, selection: $selection) {
                ForEach(options, id: \.self) { Text(libelle($0)).tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icone)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppDesign.accent)
                Text(libelle(selection))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppDesign.titleColor)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppDesign.captionColor)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Capsule().fill(AppDesign.cardBackground))
            .overlay(Capsule().strokeBorder(AppDesign.captionColor.opacity(0.18)))
            .contentShape(Capsule())
        }
        .menuOrder(.fixed)
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityLabel("\(titre) : \(libelle(selection))")
        .accessibilityHint("Ouvre la liste des choix")
    }
}

// MARK: - Chiffres sans carte

/// Chiffre principal d'un écran (à placer dans une carte).
struct ProjetChiffreHero: View {
    let titre: String
    let valeur: String
    var detail: String? = nil
    var couleur: Color = AppDesign.titleColor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(titre.uppercased())
                .font(AppTypography.metricLabel)
                .fontWeight(.medium)
                .tracking(AppTypography.metricLabelTracking * 0.6)
                .foregroundStyle(AppDesign.captionColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(valeur)
                .font(AppTypography.fontAmountLarge)
                .foregroundStyle(couleur)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(AppDesign.bodyColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Petit chiffre secondaire (libellé au-dessus, valeur en dessous), sans fond.
struct ProjetChiffreCle: View {
    let titre: String
    let valeur: String
    var detail: String? = nil
    var couleur: Color = AppDesign.titleColor

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titre)
                .font(.caption)
                .foregroundStyle(AppDesign.captionColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(valeur)
                .font(.system(.headline, design: .rounded).weight(.bold))
                .foregroundStyle(couleur)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.numericText())
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(AppDesign.captionColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// Ligne « libellé … valeur » pour les détails repliables.
struct ProjetLigneDetail: View {
    let titre: String
    let valeur: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(titre)
                    .font(.subheadline)
                    .foregroundStyle(AppDesign.titleColor)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(AppDesign.captionColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(valeur)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(AppDesign.titleColor)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Repli « Voir le détail »

/// Contenu secondaire replié par défaut ; ouverture en fondu, sans saut brutal.
struct ProjetDetailRepliable<Content: View>: View {
    var titre: String = "Voir le détail"
    var titreOuvert: String = "Masquer le détail"
    @ViewBuilder let content: Content
    @State private var ouvert = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(AppMotion.easeMedium) { ouvert.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(ouvert ? titreOuvert : titre)
                        .font(.subheadline.weight(.medium))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(ouvert ? 180 : 0))
                }
                .foregroundStyle(AppDesign.accent)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(ouvert ? "Ouvert" : "Fermé")

            if ouvert {
                VStack(alignment: .leading, spacing: 10) {
                    content
                }
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
    }
}

// MARK: - Légende de graphique

/// Légende compacte (pastille + libellé) ; passe sur deux colonnes si la ligne ne tient pas.
struct ProjetLegende: View {
    let items: [(libelle: String, couleur: Color)]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { pastilles }
            LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                alignment: .leading, spacing: 6
            ) { pastilles }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var pastilles: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, it in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(it.couleur)
                    .frame(width: 10, height: 10)
                Text(it.libelle)
                    .font(.caption)
                    .foregroundStyle(AppDesign.bodyColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

// MARK: - Axes de graphiques

enum ProjetAxe {
    /// Libellé d'axe compact : « 0 », « 850 € », « 12 k€ », « 1,2 M€ », négatifs compris.
    static func compact(_ v: Double) -> String {
        let a = abs(v)
        let signe = v < 0 ? "−" : ""
        if a < 0.5 { return "0" }
        if a >= 1_000_000 { return signe + nombre(a / 1_000_000) + " M€" }
        if a >= 1_000 { return signe + nombre(a / 1_000) + " k€" }
        return signe + "\(Int(a.rounded())) €"
    }

    private static let formateur: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 1
        return f
    }()

    private static func nombre(_ x: Double) -> String {
        let arrondi = x >= 10 ? x.rounded() : (x * 10).rounded() / 10
        return formateur.string(from: NSNumber(value: arrondi)) ?? "\(arrondi)"
    }

    /// Pas (en années) pour afficher au plus `max` graduations entre `debut` et `fin`.
    static func pasAnnees(de debut: Date, a fin: Date, max: Int = 4) -> Int {
        let annees = Calendar.current.dateComponents([.year], from: debut, to: fin).year ?? 0
        return Swift.max(1, Int((Double(annees + 1) / Double(Swift.max(1, max))).rounded(.up)))
    }
}

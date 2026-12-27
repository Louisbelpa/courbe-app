import SwiftUI

@MainActor
@Observable
final class AppEventBus {
    static let shared = AppEventBus()

    private(set) var transactionsChangedToken: Int = 0
    private(set) var manualChargesChangedToken: Int = 0
    private(set) var didDeleteAllDataToken: Int = 0

    func emitTransactionsChanged() {
        transactionsChangedToken &+= 1
    }

    func emitManualChargesChanged() {
        manualChargesChangedToken &+= 1
    }

    func emitDidDeleteAllData() {
        didDeleteAllDataToken &+= 1
    }
}

// MARK: - Motion (P1) — animations nommées

/// Animations centralisées pour un ressenti homogène (chrome, cartes, pastilles, overlays).
enum AppMotion {
    // MARK: Cartes & contenu principal
    /// Apparitions de cartes, graphiques, sections repliables — ressort principal de l’app.
    static let cardSpring: Animation = .spring(response: 0.45, dampingFraction: 0.85, blendDuration: 0.15)
    static let easeShort: Animation = .easeInOut(duration: 0.25)
    static let easeMedium: Animation = .easeInOut(duration: 0.28)
    static let easeLong: Animation = .easeInOut(duration: 0.35)

    // MARK: Chrome multi-profils (tab bar, pilules, fond accueil)
    static let chromeEase: Animation = .easeInOut(duration: 0.22)
    static let chromeBourseSpring: Animation = .spring(response: 0.42, dampingFraction: 0.92)
    static let pillSpring: Animation = .spring(response: 0.44, dampingFraction: 0.86)

    /// Affichage en courbe : la courbe d'un onglet se transforme en celle du suivant.
    static let curveTab: Animation = .smooth(duration: 0.45)

    // MARK: Pastilles d’onglets & données légères
    static let badgeSmooth: Animation = .smooth(duration: 0.28)

    // MARK: Navigation profil (animations explicites)
    static let profileSwitchSpring: Animation = .spring(response: 0.35, dampingFraction: 0.85)

    // MARK: Overlays & verrou
    static let overlay: Animation = .easeInOut(duration: 0.3)
    static let lockScreen: Animation = .easeInOut(duration: 0.25)
    static let scenePhase: Animation = .easeOut(duration: 0.2)
    static let scenePhaseIn: Animation = .easeOut(duration: 0.4)

    /// Micro-transitions (listes, segments).
    static let listSegment: Animation = .easeInOut(duration: 0.2)

    /// Léger fade pour micro-changements.
    static let subtleFade: Animation = .easeOut(duration: 0.25)

    // MARK: Sync / chargement
    static let syncProgress: Animation = .spring(response: 0.6, dampingFraction: 0.8)
    static let syncSuccess: Animation = .spring()

    /// Délai avant de recalculer un écran après une modification : la fiche ou le glissement finit son animation d'abord.
    static let reloadDelay: Duration = .milliseconds(350)

    /// À attendre en début de `.refreshable` : recharger tout de suite fige l'écran en plein geste.
    static func waitForPullAnimation() async {
        try? await Task.sleep(for: .milliseconds(400))
    }

    /// Skeleton « solde après charges » (respiration).
    static let skeletonBreathe: Animation = .easeInOut(duration: 2.45).repeatForever(autoreverses: true)
}

// MARK: - Polish transversal (P2)

/// Espacements et opacités recommandés pour états vides et hiérarchie secondaire.
enum AppPolish {
    static let emptyStateTopSpacing: CGFloat = 24
    static let emptyStateIconOpacity: Double = 0.35
    static let secondaryOnCardOpacity: Double = 0.75
    static let dividerSubtleOpacity: Double = 0.12
    /// Fond du bandeau des pilules profil (sur `captionColor`).
    static let pillStripBackgroundOpacity: Double = 0.08
}

// MARK: - Palette catégories (8 couleurs matte universelles)

/// Couleurs de catégories matte universelles, indépendantes du thème.
/// Utilisées comme valeurs par défaut quand aucune surcharge thème n'est définie.
enum CategoryPalette {
    /// Alimentation / Nourriture → vert olive matte
    static let alimentation = Color(hex: "#6B8F5E")!
    /// Transport → gris-bleu matte
    static let transport     = Color(hex: "#5C7A9E")!
    /// Logement → violet matte
    static let logement      = Color(hex: "#7A6E9E")!
    /// Santé → rose matte
    static let sante         = Color(hex: "#A8697A")!
    /// Loisirs / Restaurants → orange matte
    static let loisirs       = Color(hex: "#C4884A")!
    /// Shopping → magenta matte
    static let shopping      = Color(hex: "#9E5C7A")!
    /// Voyages → teal matte
    static let voyages       = Color(hex: "#4A8F8F")!
    /// Épargne / comptes spéciaux → vert teal distinctif
    static let epargne       = Color(hex: "#4A7A6B")!
    /// Autres / fallback → gris neutre
    static let autres        = Color(hex: "#7A7A7A")!
}

// MARK: - Affichage en courbe

enum CurveDesign {
    /// Réglages › Préférences › Affichage en courbe (activé par défaut).
    static var isActive: Bool {
        UserDefaults.standard.object(forKey: UserDefaultsKeys.curveDesign) == nil
            || UserDefaults.standard.bool(forKey: UserDefaultsKeys.curveDesign)
    }

    /// Boutons de la barre de titre : blancs sur l'en-tête coloré.
    static var barAccent: Color { isActive ? .white : AppDesign.accent }
    static var barDisabled: Color { isActive ? .white.opacity(0.5) : AppDesign.captionColor }
}

// MARK: - Design unifié

enum AppDesign {
    static let didDeleteAllDataNotification = Notification.Name("BanquePersoDidDeleteAllData")
    /// Posté quand l'utilisateur ouvre l'app en tapant sur une notification (pour afficher l'onglet Accueil).
    static let openHomeFromNotification = Notification.Name("BanquePersoOpenHomeFromNotification")
    /// Posté pour afficher l'onglet Analyse avec le segment Revenus sélectionné (depuis la carte Revenus de l'accueil).
    static let openAnalyseToRevenusNotification = Notification.Name("BanquePersoOpenAnalyseToRevenus")
    /// Posté pour afficher l'onglet Analyse avec le segment Dépenses sélectionné (depuis la carte Dépenses de l'accueil).
    static let openAnalyseToExpensesNotification = Notification.Name("BanquePersoOpenAnalyseToExpenses")
    /// Posté pour afficher l'onglet Analyse sur la catégorie Épargne (depuis l'objectif d'épargne de l'accueil).
    static let openAnalyseToEpargneCategoryNotification = Notification.Name("BanquePersoOpenAnalyseToEpargneCategory")

    /// Posté quand l'utilisateur coche/décoche une charge « déjà passée » (pour mettre à jour le solde après charges sur l'Accueil).
    static let manualChargesDidChangeNotification = Notification.Name("BanquePersoManualChargesDidChange")

    /// Posté quand une transaction est ajoutée, modifiée ou supprimée (catégorie, source, etc.)
    /// pour que les autres onglets (Dashboard, Analyse) rechargent leurs données.
    static let transactionsDidChangeNotification = Notification.Name("BanquePersoTransactionsDidChange")

    // MARK: Palette (adaptive light / dark)

    static var background:     Color { ThemeStore.current.background }
    static var cardBackground: Color { ThemeStore.current.cardBackground }

    static var accent:     Color { ThemeStore.current.accent }
    /// Fond coloré portant du texte blanc. Pour un texte ou une icône, utiliser `accent`.
    static var accentFill: Color { ThemeStore.current.accentFill }
    static var accentDark: Color { ThemeStore.current.accentDark }
    /// Argent reçu (montants et graphiques de revenus).
    static var income:     Color { ThemeStore.current.income }

    static let emerald = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1) // #34D399 plus lumineux en dark
            : UIColor(red: 0.063, green: 0.725, blue: 0.506, alpha: 1) // #10B981
    })

    static let rose = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.45, blue: 0.52, alpha: 1) // #FB7185 plus lumineux en dark
            : UIColor(red: 0.957, green: 0.247, blue: 0.369, alpha: 1) // #F43F5E
    })

    static var brickRed:     Color { ThemeStore.current.negativeStart }
    static var brickRedDeep: Color { ThemeStore.current.negativeEnd }
    static var negativeBalanceGradient: LinearGradient { ThemeStore.current.negativeGradient }

    /// Orange app (#E07A5F), remplace Color.orange système
    static let orange = Color(red: 224/255, green: 122/255, blue: 95/255) // #E07A5F

    /// Dépenses dans les graphiques et icônes. Le rouge (`brickRed`) est réservé aux problèmes : découvert, perte, budget dépassé.
    static let expense = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.58, green: 0.62, blue: 0.68, alpha: 1) // #949EAD
            : UIColor(red: 0.42, green: 0.45, blue: 0.51, alpha: 1) // #6B7382
    })

    /// Texte secondaire sur une carte colorée : assez clair pour rester lisible sur tous les thèmes.
    static let onAccentSecondary = Color.white.opacity(0.9)

    static let titleColor = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.96, green: 0.96, blue: 0.98, alpha: 1) // #F5F5FA
            : UIColor(red: 0.102, green: 0.102, blue: 0.102, alpha: 1) // #1A1A1A
    })

    static let bodyColor = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.70, green: 0.70, blue: 0.75, alpha: 1) // #B3B3BF
            : UIColor(red: 0.294, green: 0.294, blue: 0.314, alpha: 1) // #4B4B50
    })

    static let captionColor = Color(UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.55, green: 0.55, blue: 0.60, alpha: 1) // #8C8C99
            : UIColor(red: 0.420, green: 0.420, blue: 0.439, alpha: 1) // #6B6B70
    })

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accentFill, accentDark], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: Animations

    /// Animation de base pour les apparitions / transitions de cartes (alias `AppMotion.cardSpring`).
    static let defaultSpring: Animation = AppMotion.cardSpring

    /// Animation très discrète pour les petits changements d'état (alias `AppMotion.subtleFade`).
    static let subtleFade: Animation = AppMotion.subtleFade

    // MARK: Layout
    static let cardCornerRadius: CGFloat = 24
    // Quatre arrondis seulement : 24 (cartes), 12 (tuiles, boutons, icônes), 8 (petites icônes), 4 (barres, badges).
    /// Coins arrondis pour les sous-éléments (barres de progression, badges…).
    static let smallCornerRadius: CGFloat = 4
    /// Coins arrondis pour les petites icônes (≤ 34 pt) et éléments imbriqués.
    static let compactCornerRadius: CGFloat = 8
    /// Coins arrondis pour les tuiles internes, boutons, icônes.
    static let mediumCornerRadius: CGFloat = 12
    /// Marge horizontale globale des écrans (gouttière).
    /// Utilisée de façon uniforme sur tous les écrans (Accueil, Statistiques, Bourse, etc.).
    static let horizontalPadding: CGFloat = 16  // 20 → 16 (grille 8pt)
    static let cardPadding: CGFloat = 24        // 20 → 24 (grille 8pt, padding carte)

    // MARK: Icon backgrounds
    /// Taille standard pour les icônes dans les lignes de transaction / catégorie.
    static let iconBackgroundSize: CGFloat = 40
    /// Taille compacte pour les icônes dans les listes secondaires (récurrences, settings, barres catégories…).
    static let iconBackgroundSizeSmall: CGFloat = 36
    /// Coins arrondis pour les fonds d'icônes.
    static let iconCornerRadius: CGFloat = mediumCornerRadius

    // MARK: Couleurs Settings (icônes d'outils)
    static let settingsPurple   = Color(red: 167/255, green: 139/255, blue: 186/255) // #A78BBA
    static let settingsBlue     = Color(red: 107/255, green: 138/255, blue: 163/255) // #6B8AA3
    static let settingsTeal     = Color(red: 91/255, green: 154/255, blue: 139/255)  // #5B9A8B
    static let settingsSalmon   = Color(red: 232/255, green: 160/255, blue: 144/255) // #E8A090
    static let settingsBeige    = Color(red: 212/255, green: 184/255, blue: 168/255) // #D4B8A8
    static let settingsLavender = Color(red: 196/255, green: 184/255, blue: 216/255) // #C4B8D8
    static let settingsGold     = Color(red: 212/255, green: 196/255, blue: 168/255) // #D4C4A8
    static let settingsMint     = Color(red: 139/255, green: 170/255, blue: 158/255) // #8BAA9E
    static let settingsMauve    = Color(red: 184/255, green: 168/255, blue: 200/255) // #B8A8C8
    static let settingsPeach    = Color(red: 232/255, green: 168/255, blue: 152/255) // #E8A898
    static let settingsCyan     = Color(red: 124/255, green: 175/255, blue: 164/255) // #7CAFA4
    static let settingsWand     = Color(red: 156/255, green: 125/255, blue: 184/255) // #9C7DB8
    static let warmGold         = Color(red: 212/255, green: 163/255, blue: 115/255) // #D4A373
}

/// Design system typographique : constantes centralisées pour les tailles et l'espacement de texte.
///
/// Hiérarchie des montants :
///  - `amountHeroSize`   → solde principal sur la carte dashboard (40 pt)
///  - `fontAmountLarge`  → total portefeuille, solde épargne/livret (34 pt)
///  - `fontAmountMedium` → champ de saisie de montant (28 pt)
///
/// Lignes de liste (appliquer .fontWeight(.semibold) / .fontWeight(.medium) séparément) :
///  - `rowTitle`    → titre principal d'une ligne (nom transaction, compte, catégorie) — toujours .semibold
///  - `rowSubtitle` → texte secondaire d'une ligne (catégorie, date inline, note) — toujours regular
///  - `rowAmount`   → montant affiché à droite d'une ligne — toujours .semibold
///
/// Totaux & en-têtes :
///  - `sectionTotal`  → total d'une section de détail (catégorie, source revenus) — toujours .bold
///  - `sectionHeader` → en-tête de groupe de date / section de liste — toujours .semibold
///  - `metricLabel`   → label en capitales (SOLDE BANCAIRE, VALEUR TOTALE…) — toujours .medium
///
/// Icônes :
///  - `iconSizeSmall`  → icônes dans les lignes de liste (16 pt)
///  - `iconSizeMedium` → icônes dans les cartes et en-têtes de section (18 pt)
///  - `emptyStateIconSize` → icônes des états vides (40 pt)
enum AppTypography {
    // ── Montants héros ──────────────────────────────────────────────────────
    /// Le solde de l'accueil suit aussi la taille de texte de l'iPhone (`@ScaledMetric` dans `BalanceCardView`).
    static let amountHeroSize: CGFloat = 40
    static let fontAmountLarge:  Font = .system(.largeTitle, design: .rounded, weight: .bold)
    static let fontAmountMedium: Font = .system(.title, design: .rounded, weight: .bold)

    // ── Lignes de liste ─────────────────────────────────────────────────────
    /// Titre principal d'une ligne de liste. Toujours accompagné de .fontWeight(.semibold).
    static var rowTitle:   Font { CurveDesign.isActive ? .body : .subheadline }
    /// Texte secondaire d'une ligne (catégorie, date inline, note). Regular.
    static var rowSubtitle: Font { CurveDesign.isActive ? .footnote : .caption }
    /// Montant affiché à droite d'une ligne. Toujours accompagné de .fontWeight(.semibold).
    static var rowAmount:  Font { CurveDesign.isActive ? .body : .subheadline }

    // ── Totaux de sections / détails ────────────────────────────────────────
    /// Total d'une section de détail (CategoryPeriodDetail, IncomeSource…). Toujours .bold.
    static let sectionTotal: Font = .title3
    /// En-tête de groupe de date ou de section dans une List. Toujours .semibold.
    static var sectionHeader: Font { CurveDesign.isActive ? .subheadline : .caption }

    // ── Labels métriques ────────────────────────────────────────────────────
    /// Label en capitales (SOLDE BANCAIRE, VALEUR TOTALE…). Toujours .medium.
    static let metricLabel: Font = .caption
    /// Espacement lettres pour labels métriques en capitales.
    static let metricLabelTracking: CGFloat = 1.2

    // ── Icônes ──────────────────────────────────────────────────────────────
    /// Icônes dans les lignes de liste (catégorie, compte, objectif d'épargne…).
    static let iconSizeSmall:  CGFloat = 16
    /// Icônes dans les cartes et en-têtes de section.
    static let iconSizeMedium: CGFloat = 18
    /// Icônes des états vides.
    static let emptyStateIconSize: CGFloat = 40
}

/// Design system pour les espacements réutilisables.
/// Tous les spacings sont des multiples de 8pt (grille 8pt).
enum AppSpacing {
    /// Espacement vertical entre les sections dans les ScrollView (équivalent au 16 du dashboard).
    static let section: CGFloat = 16
    /// Espacement entre un titre de section et son contenu immédiat.
    static let titleToContent: CGFloat = 16  // 12 → 16 (grille 8pt)
    /// Espacement horizontal/vertical entre deux cartes dans une grille (Revenus / Dépenses, etc.).
    static let gridItem: CGFloat = 16        // 12 → 16 (grille 8pt)
    /// Espacement interne standard des petites cartes (sommes, indicateurs…).
    static let cardInner: CGFloat = 8        // 12 → 8 (micro-espace interne, grille 8pt)
}

// MARK: - Thème accueil par profil (swipe horizontal)

private struct DashboardAccentThemeKey: EnvironmentKey {
    static let defaultValue: AccentTheme? = nil
}

extension EnvironmentValues {
    /// Si non-nil, les vues concernées utilisent ce thème (celui du profil de la page) plutôt que `ThemeStore` / prefs globaux.
    var dashboardAccentTheme: AccentTheme? {
        get { self[DashboardAccentThemeKey.self] }
        set { self[DashboardAccentThemeKey.self] = newValue }
    }
}

// MARK: - Modificateur d'ombre carte

extension View {
    func cardShadow() -> some View {
        self.modifier(AdaptiveShadow())
    }

    /// Applique le thème complet à un Form/List : fond crème + lignes blanc cassé.
    func appFormStyle() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(AppDesign.background)
    }
}

private struct AdaptiveShadow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        // Affichage en courbe : cartes à plat, sans ombre.
        if CurveDesign.isActive {
            content
        } else {
            content
                .compositingGroup()
                .shadow(
                    color: colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06),
                    radius: colorScheme == .dark ? 8 : 8,
                    x: 0,
                    y: colorScheme == .dark ? 1 : 3
                )
        }
    }
}

// MARK: - Carte de section standard

struct AppSectionCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(AppDesign.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppDesign.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: AppDesign.cardCornerRadius))
            .cardShadow()
    }
}


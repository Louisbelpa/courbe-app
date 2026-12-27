import SwiftUI
import SwiftData
import UIKit

// Habille un écran existant (réglages, fiches, calendrier…) comme les écrans en courbe : barre de titre colorée,
// terminée par une courbe. Sans effet sur l'affichage classique.

private struct CurvePageHeader: ViewModifier {
    let reading: CurveReading?
    let values: [Double]
    let isMasked: Bool

    @State private var owner = UUID()
    @Environment(CurveChrome.self) private var chrome: CurveChrome?
    @Environment(\.curveTab) private var tab
    @Environment(\.curveTone) private var inheritedTone

    /// Vague décorative, quand l'écran n'a rien à tracer.
    private static var wave: [Double] { [0.5, 0.95, 0.75, 0.2, 0.35, 0.05] }

    private var tone: CurveTone { inheritedTone ?? .month(ThemeStore.current) }

    func body(content: Content) -> some View {
        if CurveDesign.isActive {
            content
                .safeAreaInset(edge: .top, spacing: 0) { header }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .background { CurveBarAppearance().frame(width: 0, height: 0).accessibilityHidden(true) }
                .onAppear { if let tab { chrome?.show(tab, owner: owner, tone: tone) } }
                .onDisappear { if let tab { chrome?.hide(tab, owner: owner) } }
        } else {
            content.navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Group {
                if let reading {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reading.label)
                            .font(.subheadline.weight(.semibold))
                        Text(reading.value)
                            .font(CurveFont.title)
                            .monospacedDigit()
                            .minimumScaleFactor(0.5)
                            .blur(radius: isMasked && reading.isAmount ? 12 : 0)
                        CurveFigures(figures: reading.figures, tone: tone, isMasked: isMasked)
                    }
                    .lineLimit(1)
                    .foregroundStyle(tone.text)
                    .padding(.horizontal, CurvePalette.margin)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                } else {
                    Color.clear.frame(height: 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                tone.fill.ignoresSafeArea(edges: .top)
            }
            CurveFill(heights: CurveVector(heights), top: -1, bottom: 26)
                .fill(tone.fill)
                .frame(height: 34)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var heights: [Double] {
        let samples = CurveSampler.samples(values.count > 1 ? values : Self.wave, softened: values.count > 1)
        let low = samples.min() ?? 0
        let span = (samples.max() ?? 0) - low
        return samples.map { span > 0.005 ? ($0 - low) / span * 0.85 : 0 }
    }
}

extension View {
    /// À la place de `.navigationBarTitleDisplayMode(.inline)`.
    /// - Parameters:
    ///   - reading: montant principal de l'écran, s'il en a un.
    ///   - values: valeurs dessinées au bas de l'en-tête (sinon une simple vague).
    func appPageHeader(_ reading: CurveReading? = nil, values: [Double] = [], isMasked: Bool = false) -> some View {
        modifier(CurvePageHeader(reading: reading, values: values, isMasked: isMasked))
    }

    /// Liste de réglages ou d'éléments, en cartes blanches.
    @ViewBuilder
    func appListStyle() -> some View {
        if CurveDesign.isActive {
            listStyle(.insetGrouped)
                .listSectionSpacing(CurvePalette.cardSpacing)
        } else {
            listStyle(.insetGrouped)
        }
    }

    /// Lignes d'une liste : sans trait entre elles dans l'affichage en courbe.
    @ViewBuilder
    func appRowBackground() -> some View {
        if CurveDesign.isActive {
            listRowBackground(CurvePalette.card)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        } else {
            listRowBackground(AppDesign.cardBackground)
        }
    }
}

/// Bouton de la barre de titre : blanc sur l'en-tête coloré, avec le même fond que les boutons des écrans principaux.
/// Le verre d'iOS 26 devient presque blanc sur nos couleurs, le texte y serait illisible.
/// Garder `ToolbarItem` pour le clavier.
struct AppToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder let content: () -> Content

    init(placement: ToolbarItemPlacement, @ViewBuilder content: @escaping () -> Content) {
        self.placement = placement
        self.content = content
    }

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) { styled }
                .sharedBackgroundVisibility(CurveDesign.isActive ? .hidden : .automatic)
        } else {
            ToolbarItem(placement: placement) { styled }
        }
    }

    @ViewBuilder
    private var styled: some View {
        if CurveDesign.isActive {
            content()
                .tint(.white)
                .buttonStyle(CurveBarButtonStyle())
        } else {
            content()
        }
    }
}

private struct CurveBarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: 40, minHeight: 40)
            // Sur le bouton entier, fond compris : à gauche, la barre ne propose que la largeur d'une icône.
            .fixedSize()
            .background(.white.opacity(configuration.isPressed ? 0.3 : 0.16), in: Capsule())
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Capsule())
    }
}

/// Passe la barre de titre en apparence sombre : champ de recherche foncé, texte blanc, et retire la bulle de verre
/// du bouton retour, qui devenait presque fluo sur nos couleurs.
/// `toolbarColorScheme` ne change que le titre.
struct CurveBarAppearance: UIViewControllerRepresentable {
    final class Controller: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        private func apply() {
            guard let navigationController else { return }
            navigationController.navigationBar.overrideUserInterfaceStyle = .dark
            navigationController.navigationBar.tintColor = .white
            // Le bouton retour appartient à l'écran précédent. Garder celui d'iOS conserve le glissement pour revenir.
            if #available(iOS 26.0, *), let previous = navigationController.viewControllers.dropLast().last {
                let back = previous.navigationItem.backBarButtonItem ?? UIBarButtonItem(title: previous.navigationItem.title)
                back.hidesSharedBackground = true
                back.tintColor = .white
                previous.navigationItem.backBarButtonItem = back
            }
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}

private struct CurveToneKey: EnvironmentKey {
    static let defaultValue: CurveTone? = nil
}

extension EnvironmentValues {
    /// Couleur de l'écran principal, reprise par les pages ouvertes depuis lui.
    var curveTone: CurveTone? {
        get { self[CurveToneKey.self] }
        set { self[CurveToneKey.self] = newValue }
    }
}

#if DEBUG
/// Ouvre directement un écran pour les captures automatiques (`-courbePage comptes`).
struct ScreenshotPage: View {
    static var requested: String? { UserDefaults.standard.string(forKey: "courbePage") }

    let profile: UserProfile
    let theme: AccentTheme
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \BanquePerso.Category.sortOrder) private var categories: [BanquePerso.Category]

    var body: some View {
        switch Self.requested {
        case "fiche": AddTransactionView()
        case "recherche": GlobalSearchView()
        case "profil": ProfileEditorView(editingProfile: profile)
        case "categoriser": RecentCategoryPickerSheet(selectedIds: [], categories: categories) {}
        default: NavigationStack { page }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch Self.requested {
        case "comptes": AccountsSettingsView()
        case "preferences": PreferencesSettingsView()
        case "organisation": OrganisationSettingsView()
        case "outils": ToolsDataSettingsView()
        case "categories": CategoriesView()
        case "calendrier": ForecastCalendarView(profile: profile, accentTheme: theme)
        case "cout": SubscriptionsOverviewView(accentTheme: theme)
        case "budgets": BudgetOverviewView()
        case "objectifs": SavingsGoalsView()
        case "bilan": AnnualSummaryView()
        case "statistiques": ChartsView()
        case "detecter": RecurrenceDetectorView()
        default:
            if let account = accounts.first { AccountTransactionsView(account: account) }
        }
    }
}
#endif

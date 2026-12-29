import SwiftUI
import SwiftData
import UIKit

// Habille un écran existant (réglages, fiches, calendrier…) comme les écrans en courbe : barre de titre colorée,
// terminée par une courbe. Sans effet sur l'affichage classique.

private struct CurvePageHeader: ViewModifier {
    let reading: CurveReading?
    let values: [Double]
    let isMasked: Bool
    let search: Binding<String>?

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
                .modifier(CurveBackButton())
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
                } else if let search {
                    searchField(search)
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

    private func searchField(_ text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Rechercher", text: text, prompt: Text("Rechercher…").foregroundStyle(tone.text.opacity(0.8)))
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Effacer")
            }
        }
        .foregroundStyle(tone.text)
        .tint(tone.text)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .background(.white.opacity(0.16), in: Capsule())
        .padding(.horizontal, CurvePalette.cardMargin)
        .padding(.top, 6)
        .padding(.bottom, 8)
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
    ///   - search: champ de recherche dans l'en-tête ; celui d'iOS est illisible sur nos couleurs.
    func appPageHeader(
        _ reading: CurveReading? = nil, values: [Double] = [], isMasked: Bool = false, search: Binding<String>? = nil
    ) -> some View {
        modifier(CurvePageHeader(reading: reading, values: values, isMasked: isMasked, search: search))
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

/// Bouton retour des écrans colorés. Celui d'iOS 26 est une bulle de verre presque fluo sur nos couleurs, quels que
/// soient les réglages de la barre : on le remplace par le même bouton que les autres, en gardant le glissement
/// depuis le bord pour revenir.
struct CurveBackButton: ViewModifier {
    @State private var isPushed = false
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .background { PushReader(isPushed: $isPushed).frame(width: 0, height: 0).accessibilityHidden(true) }
            .navigationBarBackButtonHidden(isPushed)
            .toolbar {
                if isPushed {
                    AppToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Retour")
                    }
                }
            }
    }

    /// Dit si la page a été ouverte depuis une autre (et non affichée seule dans une feuille).
    private struct PushReader: UIViewControllerRepresentable {
        @Binding var isPushed: Bool

        final class Controller: UIViewController {
            var onChange: (Bool) -> Void = { _ in }

            override func viewWillAppear(_ animated: Bool) {
                super.viewWillAppear(animated)
                guard let navigationController else { return }
                navigationController.navigationBar.overrideUserInterfaceStyle = .dark
                // iOS coupe ce geste dès que son bouton retour est masqué.
                navigationController.interactivePopGestureRecognizer?.delegate = PopGesture.shared
                onChange(navigationController.viewControllers.count > 1)
            }
        }

        func makeUIViewController(context: Context) -> Controller {
            let controller = Controller()
            controller.onChange = { value in if isPushed != value { isPushed = value } }
            return controller
        }

        func updateUIViewController(_ controller: Controller, context: Context) {}
    }

    private final class PopGesture: NSObject, UIGestureRecognizerDelegate {
        static let shared = PopGesture()

        // Jamais à la racine ni pendant une transition : la navigation resterait bloquée.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let navigation = gesture.view?.next as? UINavigationController else { return false }
            return navigation.viewControllers.count > 1 && navigation.transitionCoordinator == nil
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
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
    @Query(sort: \FinaryAccount.balance, order: .reverse) private var placements: [FinaryAccount]
    @State private var portfolio = PortfolioViewModel()

    var body: some View {
        switch Self.requested {
        case "fiche": AddTransactionView()
        case "recherche": GlobalSearchView()
        case "profil": ProfileEditorView(editingProfile: profile)
        case "assistant":
            FinanceAssistantView(
                periodStart: Date().addingTimeInterval(-30 * 86_400), periodEnd: Date(), profileTheme: theme, onClose: {}
            )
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
        case "bilan": CurveYearView(profile: profile, year: Calendar.current.component(.year, from: Date())).environment(\.curveTone, .analysis(theme))
        case "statistiques", "tendances", "comparer":
            CurveStatisticsView(
                profile: profile,
                tab: Self.requested == "tendances" ? .categories : Self.requested == "comparer" ? .comparison : .summary
            )
            .environment(\.curveTone, .analysis(theme))
        case "solde": CurveBalanceView(profile: profile).environment(\.curveTone, .analysis(theme))
        case "finary": FinaryView(showsSampleAccounts: true).environment(\.curveTone, .wealth(theme))
        case "detecter": RecurrenceDetectorView()
        case "epargne": EpargneDetailView().environment(\.curveTone, .wealth(theme))
        case "bourse": CurvePortfolioView(profile: profile, portfolio: portfolio).environment(\.curveTone, .wealth(theme))
        case "placement":
            if let account = placements.first {
                FinaryAccountDetailView(
                    account: account,
                    positions: MarketBook.load(profileId: profile.id).valued(account.id)?.positions ?? [],
                    quantitiesSince: Date()
                )
                .environment(\.curveTone, .wealth(theme))
            }
        case "projet": ProjetRootView(profileId: profile.id)
        default:
            if let account = accounts.first { AccountTransactionsView(account: account) }
        }
    }
}
#endif

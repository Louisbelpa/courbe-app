import SwiftData
import SwiftUI

/// Remplace `TabView` + `tabViewStyle(.page)` pour l’accueil multi-profils.
///
/// **Problème avec TabView page** : UIKit utilise typiquement un `UIPageViewController` qui embarque,
/// pour *chaque* profil, un arbre lourd (`DashboardView` + `ScrollView` vertical + `@Query` / `@Observable`).
///
/// **Pager SwiftUI (iOS 18+)** : un seul `ScrollView` horizontal paginé + `ScrollPosition`.
///
/// **Données** : `switchToImmediate` reste sur `ScrollPhase == .idle` (évite le jank).
/// **Chrome** (pilules + tab bar) : `homePagerChromeProfileId` suit `scrollPosition` tout de suite → pas de latence visuelle.
struct ProfileHomeHorizontalPager: View {
    @Environment(ProfileManager.self) private var profileManager

    @State private var scrollPosition = ScrollPosition(idType: UUID.self)
    /// Pendant un alignement programmatique (pastille / `activeProfile`), ignorer les commits issus du scroll.
    @State private var suppressScrollDerivedProfileCommit = false
    /// True pendant la transition horizontal paging (SwiftUI), afin d’éviter tout réalignement programmatique qui peut provoquer un flash.
    @State private var isHorizontalPaging = false
    /// Profil "attendu" pour l'opacité anti-flash : mémorisé sur le dernier `sid` non-nil.
    /// Evite un blink quand `scrollPosition.viewID` repasse brièvement à `nil` à la fin du swipe.
    @State private var visibilityProfileId: UUID?
    var body: some View {
        GeometryReader { geo in
            let pageWidth = max(geo.size.width, 1)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(profileManager.profiles) { profile in
                        // Anti-flash : pendant le paging, les vues adjacentes peuvent afficher
                        // brièvement des données de la page précédente (SwiftData/@Query + timing).
                        // On ne laisse visible qu’au profil "attendu" (override swipe ou actif).
                        // Priorité à la position réelle du pager via un sid stable (si déjà capturé),
                        // puis override swipe, puis actif.
                        let expectedProfileId = visibilityProfileId ?? profileManager.homePagerChromeProfileId ?? profileManager.activeProfile.id
                        let shouldMaskForAntiFlash = !isHorizontalPaging
                        DashboardView(profile: profile)
                            .modelContainer(profileManager.containerFor(profile))
                            .environment(\.dashboardAccentTheme, ProfilePreferences.readAccentTheme(for: profile.id))
                            .frame(width: pageWidth)
                            .id(profile.id)
                            // Désactive les animations implicites : sinon on voit un "blink" lors du switch d’expectedProfileId.
                            .transaction { tx in tx.animation = nil }
                            // Pendant le swipe, on laisse les pages adjacentes visibles pour une transition naturelle.
                            // À l'arrêt, on réactive le masque anti-flash.
                            .opacity(shouldMaskForAntiFlash ? (profile.id == expectedProfileId ? 1.0 : 0.001) : 1.0)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition($scrollPosition)
            .onChange(of: scrollPosition) { _, _ in
                guard !suppressScrollDerivedProfileCommit else { return }
                if let sid = scrollPosition.viewID(type: UUID.self) {
                    profileManager.setHomePagerChromeProfileIdForSwipe(sid)
                    visibilityProfileId = sid
                }
            }
            .onScrollPhaseChange { oldPhase, newPhase in
                isHorizontalPaging = (newPhase != .idle)
                if newPhase == .idle, oldPhase != .idle {
                    commitVisibleProfileIfNeeded()
                }
            }
            .onAppear {
                // Pendant un paging, on ne force aucun scrollTo : ça peut afficher brièvement l’ancien profil.
                // L’override chrome est piloté par `scrollPosition` via `onChange`.
                let pid = (profileManager.homePagerChromeProfileId ?? profileManager.activeProfile.id)
                if profileManager.homePagerChromeProfileId == nil {
                    profileManager.setHomePagerChromeProfileIdForSwipe(pid)
                }
                visibilityProfileId = pid

                let currentSid = scrollPosition.viewID(type: UUID.self)
                if isHorizontalPaging {
                    suppressScrollDerivedProfileCommit = false
                    return
                }

                // On force uniquement si la position n’est pas encore définie (initialisation).
                guard currentSid == nil else {
                    suppressScrollDerivedProfileCommit = false
                    return
                }

                suppressScrollDerivedProfileCommit = true
                var txn = SwiftUI.Transaction()
                txn.disablesAnimations = true
                withTransaction(txn) {
                    var p = scrollPosition
                    p.scrollTo(id: pid)
                    scrollPosition = p
                }
                suppressScrollDerivedProfileCommit = false
            }
            .onChange(of: profileManager.activeProfile.id) { _, newId in
                if scrollPosition.viewID(type: UUID.self) != newId {
                    applyProgrammaticScrollToProfile(newId)
                }
            }
            .onChange(of: profileManager.profiles.map(\.id)) { _, _ in
                applyProgrammaticScrollToProfile(profileManager.activeProfile.id)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Scroll horizontal pour suivre `activeProfile` (pastille / liste profils) : pas d’animations implicites.
    private func applyProgrammaticScrollToProfile(_ id: UUID) {
        suppressScrollDerivedProfileCommit = true
        var txn = SwiftUI.Transaction()
        txn.disablesAnimations = true
        withTransaction(txn) {
            var p = scrollPosition
            p.scrollTo(id: id)
            scrollPosition = p
        }
        Task { @MainActor in
            await Task.yield()
            await Task.yield()
            suppressScrollDerivedProfileCommit = false
        }
    }

    /// Une frame après `idle` pour que `ScrollPosition` soit figé, puis `switchToImmediate` si besoin.
    private func commitVisibleProfileIfNeeded() {
        guard !suppressScrollDerivedProfileCommit else { return }
        Task { @MainActor in
            await Task.yield()
            guard !suppressScrollDerivedProfileCommit else { return }
            guard let sid = scrollPosition.viewID(type: UUID.self),
                  let match = profileManager.profiles.first(where: { $0.id == sid }) else { return }
            if match.id != profileManager.activeProfile.id {
                // Aligner l'override chrome sur le profil visible avant de basculer le contenu.
                if profileManager.homePagerChromeProfileId != match.id {
                    var txn = SwiftUI.Transaction()
                    txn.disablesAnimations = true
                    withTransaction(txn) {
                        profileManager.setHomePagerChromeProfileIdForSwipe(match.id)
                    }
                }
                profileManager.switchToImmediateFromSwipe(match)
            } else {
                // Ne pas "vider" l'override quand le swipe est terminé :
                // vider l'override (override -> activeProfile) déclenche un micro-sacc sur la pastille.
                // La réconciliation est faite au click de pastille via `switchToImmediate`.
                return
            }
        }
    }
}

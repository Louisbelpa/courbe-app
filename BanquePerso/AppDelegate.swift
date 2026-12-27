import UIKit
import UserNotifications

/// AppDelegate utilisé pour enregistrer la tâche de rafraîchissement en arrière-plan et gérer le clic sur les notifications.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundBalanceRefreshManager.shared.registerTask()
        BackgroundTransactionSyncManager.shared.registerTask()
        UNUserNotificationCenter.current().delegate = self

        Self.styleTabBar(isCurve: CurveDesign.isActive)

        let pageBg = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)
                : UIColor(red: 0.965, green: 0.965, blue: 0.969, alpha: 1) // #F6F6F7
        }
        UITableView.appearance().backgroundColor = pageBg
        UICollectionView.appearance().backgroundColor = pageBg

        return true
    }

    /// À rappeler quand l'affichage change : seules les barres créées ensuite suivent.
    static func styleTabBar(isCurve: Bool) {
        let tabBarAppearance = UITabBarAppearance()
        tabBarAppearance.configureWithOpaqueBackground()
        tabBarAppearance.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 1)
                : UIColor.white
        }
        tabBarAppearance.shadowColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? .clear
                : UIColor.black.withAlphaComponent(0.08)
        }
        // Affichage en courbe : onglets sans icône, le texte prend sa place au milieu de la barre.
        if isCurve {
            let items = tabBarAppearance.stackedLayoutAppearance
            for state in [items.normal, items.selected] {
                state.titlePositionAdjustment = UIOffset(horizontal: 0, vertical: -12)
                state.titleTextAttributes = [.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]
            }
        }
        UITabBar.appearance().standardAppearance = tabBarAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabBarAppearance
    }

    /// Au clic sur une notification (solde 9h/19h), ouvrir l'onglet Accueil.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        NotificationCenter.default.post(name: AppDesign.openHomeFromNotification, object: nil)
        completionHandler()
    }
}

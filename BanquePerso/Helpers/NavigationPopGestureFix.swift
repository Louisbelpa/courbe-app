import SwiftUI

/// Désactive le geste de pop à la racine pour éviter un crash au swipe retour
/// (onglet Analyse ouvert depuis la carte Revenus/Dépenses).
struct NavigationPopGestureFix: UIViewRepresentable {
    /// Quand true, désactive le swipe retour (évite qu’il prenne la main sur le glissement de sélection).
    var suppressInteractivePop: Bool = false

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async {
            guard let nav = uiView.findNavigationController() else { return }
            let count = nav.viewControllers.count
            nav.interactivePopGestureRecognizer?.isEnabled = (count > 1) && !suppressInteractivePop
        }
    }
}

extension UIView {
    func findNavigationController() -> UINavigationController? {
        var r: UIResponder? = self
        while let n = r?.next {
            if let vc = n as? UIViewController, let nav = vc.navigationController {
                return nav
            }
            r = n
        }
        return nil
    }
}

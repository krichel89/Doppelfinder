import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let store = Store()
        let panes = PanesController(store: store)
        let sidebar = SidebarController(store: store, panes: panes)
        let split = UISplitViewController(style: .doubleColumn)
        split.setViewController(sidebar, for: .primary)
        split.setViewController(panes, for: .secondary)
        split.preferredSplitBehavior = .tile
        split.delegate = self
        let w = UIWindow(windowScene: scene)
        w.rootViewController = split
        w.makeKeyAndVisible()
        window = w
        store.connectAll()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Dateien können sich in der Zwischenzeit überall geändert haben.
        (window?.rootViewController as? UISplitViewController).flatMap {
            $0.viewController(for: .secondary) as? PanesController
        }?.reloadBoth()
    }
}

extension SceneDelegate: UISplitViewControllerDelegate {
    func splitViewController(_ svc: UISplitViewController,
                             topColumnForCollapsingToProposedTopColumn proposed: UISplitViewController.Column) -> UISplitViewController.Column {
        return .secondary
    }
}

/// Schriftgröße, gemeinsam für beide Seiten.
enum PadLook {
    static let normal: CGFloat = 16
    static let sizes: ClosedRange<CGFloat> = 12...28

    static var size: CGFloat {
        get {
            let saved = CGFloat(UserDefaults.standard.double(forKey: "fontSize"))
            return sizes.contains(saved) ? saved : normal
        }
        set { UserDefaults.standard.set(Double(min(max(newValue, sizes.lowerBound), sizes.upperBound)), forKey: "fontSize") }
    }

    static var font: UIFont { return .systemFont(ofSize: size) }
    static var smallFont: UIFont { return .systemFont(ofSize: size - 3) }
}

extension UIViewController {
    func showError(_ title: String, _ text: String) {
        let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    func askText(_ title: String, button: String, value: String, then: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField {
            $0.text = value
            $0.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: button, style: .default) { [weak alert] _ in
            then(alert?.textFields?.first?.text ?? "")
        })
        present(alert, animated: true)
    }
}

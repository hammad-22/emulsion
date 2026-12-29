import EmulsionKit
import SwiftUI
import UIKit

extension View {
    /// Shows an auto-save error over whichever screen, sheet or menu is open, in a window of its own: a capture can fail to
    /// save at any time, and in the app's window another alert or a closing screen would take this one away unread.
    func autoSaveErrorAlert(_ saver: CaptureAutoSaver?, isShowing: Binding<Bool>) -> some View {
        task(id: saver?.errorMessage) {
            guard let saver, let message = saver.errorMessage else { return }
            while !Task.isCancelled {
                if !isShowing.wrappedValue, let scene = UIWindowScene.active {
                    UIWindow.showAlert(message, in: scene) { isShowing.wrappedValue = false }
                    isShowing.wrappedValue = true
                    saver.errorMessage = nil
                    return
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }
}

extension UIWindow {
    /// The OK action keeps the window alive until it is tapped.
    fileprivate static func showAlert(_ title: String, in scene: UIWindowScene, onDismiss: @escaping () -> Void) {
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.windowLevel = .alert
        window.makeKeyAndVisible()
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addAction(
            UIAlertAction(title: String(localized: "OK"), style: .default) { _ in
                window.isHidden = true
                onDismiss()
            })
        host.present(alert, animated: true)
    }
}

extension UIWindowScene {
    fileprivate static var active: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }
    }
}

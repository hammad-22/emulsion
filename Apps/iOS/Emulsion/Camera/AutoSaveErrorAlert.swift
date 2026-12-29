import EmulsionKit
import SwiftUI
import UIKit

extension View {
    /// Shows an auto-save error over whichever screen, sheet or menu is open, in a window of its own: a capture can fail to
    /// save at any time, and in the app's window another alert or a closing screen would take this one away unread.
    func autoSaveErrorAlert(_ saver: CaptureAutoSaver?, isShowing: Binding<Bool>) -> some View {
        task(id: saver?.error) {
            guard let saver, let error = saver.error else { return }
            while !Task.isCancelled {
                if !isShowing.wrappedValue, let scene = UIWindowScene.active {
                    UIWindow.showAlert(error, in: scene) { isShowing.wrappedValue = false }
                    isShowing.wrappedValue = true
                    saver.error = nil
                    return
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }
}

extension UIWindow {
    /// The actions keep the window alive until one is tapped.
    fileprivate static func showAlert(_ error: CaptureAutoSaver.Failure, in scene: UIWindowScene, onDismiss: @escaping () -> Void) {
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.windowLevel = .alert
        window.makeKeyAndVisible()
        let alert = UIAlertController(title: error.localizedDescription, message: nil, preferredStyle: .alert)
        let close = {
            window.isHidden = true
            onDismiss()
        }
        if error == .accessDenied {
            alert.addAction(
                UIAlertAction(title: String(localized: "Open Settings"), style: .default) { _ in
                    close()
                    UIApplication.shared.open(.appSettings)
                })
        }
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel) { _ in close() })
        host.present(alert, animated: true)
    }
}

extension UIWindowScene {
    fileprivate static var active: UIWindowScene? {
        UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }
    }
}

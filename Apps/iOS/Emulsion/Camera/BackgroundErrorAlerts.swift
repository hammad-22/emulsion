import EmulsionKit
import SwiftUI
import UIKit

/// Alerts over whichever screen, sheet or menu is open, in a window of their own: a capture or an import can fail at any
/// time, and in the app's window another alert or a closing screen would take this one away unread.
extension View {
    func autoSaveErrorAlert(_ saver: CaptureAutoSaver?, isShowing: Binding<Bool>) -> some View {
        task(id: saver?.error) {
            guard let saver, let error = saver.error else { return }
            await UIWindow.showAlert(error.localizedDescription, offersSettings: error == .accessDenied, isShowing: isShowing) {
                saver.error = nil
            }
        }
    }

    func importErrorAlert(_ error: Binding<String?>, isShowing: Binding<Bool>) -> some View {
        task(id: error.wrappedValue) {
            guard let message = error.wrappedValue else { return }
            await UIWindow.showAlert(String(localized: "Couldn't import"), message: message, isShowing: isShowing) {
                error.wrappedValue = nil
            }
        }
    }
}

extension String? {
    /// Adds a line, so an error waiting to be shown isn't replaced.
    mutating func append(_ error: any Error) {
        self = [self, error.localizedDescription].compactMap(\.self).joined(separator: "\n")
    }
}

extension UIWindow {
    /// Waits for the alert before it to close.
    fileprivate static func showAlert(
        _ title: String, message: String? = nil, offersSettings: Bool = false, isShowing: Binding<Bool>, onShow: () -> Void
    ) async {
        while !Task.isCancelled {
            if !isShowing.wrappedValue, let scene = UIWindowScene.active {
                present(title, message: message, offersSettings: offersSettings, in: scene) { isShowing.wrappedValue = false }
                isShowing.wrappedValue = true
                onShow()
                return
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
    }

    /// The actions keep the window alive until one is tapped.
    private static func present(
        _ title: String, message: String?, offersSettings: Bool, in scene: UIWindowScene, onDismiss: @escaping () -> Void
    ) {
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.windowLevel = .alert
        window.makeKeyAndVisible()
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let close = {
            window.isHidden = true
            onDismiss()
        }
        if offersSettings {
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

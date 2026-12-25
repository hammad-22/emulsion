import EmulsionKit
import SwiftUI
import UIKit

extension View {
    /// Shows an auto-save error over whichever screen, sheet or menu is on top. SwiftUI drops an alert asked for while its
    /// view presents something else, and a capture can fail to save at any time. While `shown` is set, the
    /// camera holds back its own alerts, which would close this one unread.
    func autoSaveErrorAlert(_ saver: CaptureAutoSaver?, shown: Binding<UIAlertController?>) -> some View {
        task(id: saver?.errorMessage) {
            guard let saver, let message = saver.errorMessage else { return }
            while !Task.isCancelled {
                if let screen = UIViewController.readyToPresent {
                    let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    screen.present(alert, animated: true)
                    shown.wrappedValue = alert
                    // Watched, not left to the OK button: a screen that closes takes its alert with it.
                    Task {
                        while alert.presentingViewController != nil { try? await Task.sleep(for: .seconds(0.1)) }
                        // The next error's alert may already be up.
                        if shown.wrappedValue === alert { shown.wrappedValue = nil }
                    }
                    saver.errorMessage = nil
                    return
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }
}

extension UIViewController {
    /// The app window's topmost screen; nil while another alert shows or a screen is opening or closing.
    fileprivate static var readyToPresent: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication && $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top is UIAlertController || top.isBeingPresented || top.isBeingDismissed ? nil : top
    }
}

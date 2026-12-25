import EmulsionKit
import SwiftUI
import UIKit

extension View {
    /// Shows an auto-save error over whichever screen, sheet or menu is on top. SwiftUI drops an alert asked for while its
    /// view presents something else, and a capture can fail to save at any time.
    func autoSaveErrorAlert(_ saver: CaptureAutoSaver?) -> some View {
        task(id: saver?.errorMessage) {
            guard let saver, let message = saver.errorMessage else { return }
            while !Task.isCancelled {
                if let screen = UIViewController.readyToPresent {
                    let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    screen.present(alert, animated: true)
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

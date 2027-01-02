import SwiftUI

/// The buttons of an alert about saving to Photos.
struct PhotosAccessActions: View {
    let isDenied: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        if isDenied { Button("Open Settings") { openURL(.appSettings) } }
        Button("OK", role: .cancel) {}
    }
}

extension URL {
    /// Emulsion's page in the Settings app. Force unwrap: a constant system URL.
    static let appSettings = URL(string: UIApplication.openSettingsURLString)!
}

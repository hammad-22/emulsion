import SwiftUI

/// Acknowledgments, under About Emulsion in the app menu.
struct AcknowledgmentsCommand: Commands {
    static let windowID = "acknowledgments"
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Acknowledgments") { openWindow(id: Self.windowID) }
        }
    }
}

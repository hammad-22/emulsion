import EmulsionKit
import Foundation

/// The contact sheet's photos, in the order shown, and which are selected. A reference, because SwiftUI keeps calling the
/// `onKeyPress` closure made when the sheet took focus, and values captured there go stale.
@MainActor @Observable final class LibrarySelection {
    var photos = PhotoSelection()
    private(set) var shown: [UUID] = []

    /// The one photo Return opens.
    var single: UUID? { photos.ids.count == 1 ? photos.ids.first : nil }

    func show(_ ids: [UUID]) {
        shown = ids
        photos.keep(ids)
    }
}

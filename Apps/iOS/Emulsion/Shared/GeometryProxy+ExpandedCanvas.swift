import SwiftUI

extension GeometryProxy {
    /// Whether the system split arrangement owns the canvas; see Apps/iOS/AGENTS.md, "Expanded canvas".
    func isExpandedCanvas(horizontalSizeClass: UserInterfaceSizeClass?, verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        guard #available(iOS 27.1, *) else { return false }
        return !reservedRegions(kind: .division, options: .includeInactive).isEmpty
            || (horizontalSizeClass == .regular && verticalSizeClass == .regular)
    }

    /// The active fold when it runs from top to bottom, in this view's own coordinates and layout direction.
    var verticalFold: CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        return reservedRegions(kind: .division).map(\.frame).first { $0.height > $0.width }
    }
}

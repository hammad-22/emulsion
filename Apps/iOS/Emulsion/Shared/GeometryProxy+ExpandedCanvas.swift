import SwiftUI

extension GeometryProxy {
    /// Whether the system split arrangement owns the canvas; see Apps/iOS/AGENTS.md, "Expanded canvas".
    func isExpandedCanvas(horizontalSizeClass: UserInterfaceSizeClass?, verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        guard #available(iOS 27.1, *) else { return false }
        return !reservedRegions(kind: .division, options: .includeInactive).isEmpty
            || (horizontalSizeClass == .regular && verticalSizeClass == .regular)
    }

    /// The fold of a partly open iPhone Duo when it crosses this view along `axis`, in this view's own coordinates and layout direction.
    func activeFold(along axis: Axis) -> CGRect? {
        guard #available(iOS 27.1, *) else { return nil }
        let bounds = CGRect(origin: .zero, size: size)
        return reservedRegions(kind: .division).map(\.frame).first {
            ($0.height > $0.width) == (axis == .vertical) && $0.intersects(bounds)
        }
    }
}

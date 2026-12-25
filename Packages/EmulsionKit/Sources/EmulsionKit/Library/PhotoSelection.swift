import Foundation

/// Which photos are selected in a grid, following Finder: a click selects one, Command-click adds or removes one,
/// Shift-click selects everything from the last clicked photo.
public struct PhotoSelection: Equatable, Sendable {
    public enum Click: Sendable { case only, toggle, extend }

    public private(set) var ids: Set<UUID> = []
    /// Where Shift-click and the arrow keys start from.
    public private(set) var anchor: UUID?

    public init() {}

    public mutating func click(_ id: UUID, _ click: Click = .only, in ordered: [UUID]) {
        switch click {
        case .only:
            ids = [id]
            anchor = id
        case .toggle:
            if ids.remove(id) == nil {
                ids.insert(id)
                anchor = id
            } else if anchor == id {
                anchor = ordered.first(where: ids.contains)
            }
        case .extend:
            guard let anchor, let start = ordered.firstIndex(of: anchor), let end = ordered.firstIndex(of: id) else {
                self.click(id, in: ordered)
                return
            }
            ids = Set(ordered[min(start, end)...max(start, end)])
        }
    }

    public mutating func selectAll(_ ordered: [UUID]) {
        ids = Set(ordered)
        anchor = ordered.first
    }

    /// Selects the photo `offset` places after the anchor, stopping at either end; the first photo when nothing is selected.
    public mutating func move(by offset: Int, in ordered: [UUID]) {
        guard !ordered.isEmpty else { return }
        let current = anchor.flatMap { ordered.firstIndex(of: $0) }
        let next = current.map { min(max(0, $0 + offset), ordered.count - 1) } ?? 0
        click(ordered[next], in: ordered)
    }

    /// Drops photos no longer in the grid (deleted, or filtered out), so an action never reaches one that isn't shown.
    public mutating func keep(_ ordered: [UUID]) {
        ids.formIntersection(ordered)
        if let anchor, !ids.contains(anchor) { self.anchor = ordered.first(where: ids.contains) }
    }
}

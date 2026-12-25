/// Which way a camera points, seen from the display showing its picture.
public enum CameraFacing: Sendable {
    case away, toward
}

public struct CameraIdentity: Sendable, Hashable {
    public let id: String
    public let isFront: Bool

    public init(id: String, isFront: Bool) {
        self.id = id
        self.isFront = isFront
    }
}

/// Which way each camera points, seen from one view. See Packages/EmulsionKit/NOTES.md, "CameraDirections".
public struct CameraDirections: Sendable, Equatable {
    private let toward: Set<String>
    private let away: Set<String>

    /// Before a view reports: front cameras point toward the viewer, rear cameras away.
    public static let byPosition = CameraDirections(toward: [], away: [])

    public init(toward: Set<String>, away: Set<String>) {
        self.toward = toward
        self.away = away
    }

    public func facing(of camera: CameraIdentity) -> CameraFacing {
        if toward.contains(camera.id) { return .toward }
        if away.contains(camera.id) { return .away }
        return camera.isFront ? .toward : .away
    }
}

/// Groups of cameras a viewfinder switches between, preferred first: the rear lenses together, then each front camera.
struct CameraRoster: Sendable {
    let groups: [[CameraIdentity]]

    /// The best group pointing the other way.
    func opposite(of camera: CameraIdentity, in directions: CameraDirections) -> Int? {
        let facing = directions.facing(of: camera)
        return groups.firstIndex { $0.first.map { directions.facing(of: $0) != facing } ?? false }
    }

    /// What takes over from a front camera that a fold turned away from the viewer. Rear lenses always stay: they are
    /// the better cameras, and a rear lens turned toward the viewer is how Duo takes a selfie with one.
    func replacement(for camera: CameraIdentity, from old: CameraDirections, to new: CameraDirections) -> Int? {
        guard camera.isFront, old.facing(of: camera) == .toward, new.facing(of: camera) == .away else { return nil }
        return opposite(of: camera, in: new)
    }
}

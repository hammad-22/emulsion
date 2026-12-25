public struct CameraIdentity: Sendable, Hashable {
    let id: String
    let isFront: Bool
}

/// Which way each camera points, seen from one view. See Packages/EmulsionKit/NOTES.md, "CameraDirections".
public struct CameraDirections: Sendable, Equatable {
    private let toward: Set<String>
    private let away: Set<String>

    /// Before a view reports: front cameras point toward the viewer, rear cameras away.
    static let byPosition = CameraDirections(toward: [], away: [])

    init(toward: Set<String>, away: Set<String>) {
        self.toward = toward
        self.away = away
    }

    func facesViewer(_ camera: CameraIdentity) -> Bool {
        toward.contains(camera.id) || (camera.isFront && !away.contains(camera.id))
    }

    /// The first of `cameras`, best first, that points the other way.
    func opposite(of camera: CameraIdentity, among cameras: [CameraIdentity]) -> CameraIdentity? {
        cameras.first { facesViewer($0) != facesViewer(camera) }
    }
}

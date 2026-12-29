public struct CameraIdentity: Sendable, Hashable {
    let id: String
    let isFront: Bool
}

/// Which way each camera points, seen from one view. See Packages/EmulsionKit/NOTES.md, "CameraDirections".
public struct CameraDirections: Sendable, Equatable {
    private let toward: Set<CameraIdentity>
    private let away: Set<CameraIdentity>

    /// Before a view reports: front cameras point toward the viewer, rear cameras away.
    static let byPosition = CameraDirections(toward: [], away: [])

    init(toward: Set<CameraIdentity>, away: Set<CameraIdentity>) {
        self.toward = toward
        self.away = away
    }

    /// A view that lists front cameras leaves out the ones it can't use, such as Duo's inner one when closed. An iPhone with
    /// one display never lists its front camera, so position decides there.
    func facesViewer(_ camera: CameraIdentity) -> Bool {
        toward.contains(camera) || (camera.isFront && !toward.union(away).contains(where: \.isFront))
    }

    /// The first of `cameras`, best first, that points the other way.
    func opposite(of camera: CameraIdentity, among cameras: [CameraIdentity]) -> CameraIdentity? {
        cameras.first { facesViewer($0) != facesViewer(camera) }
    }
}

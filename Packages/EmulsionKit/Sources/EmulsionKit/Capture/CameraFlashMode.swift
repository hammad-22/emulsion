/// Raw values are stored in the Lab build's capture sidecars (`CaptureInfo`); never rename them.
public enum CameraFlashMode: String, Codable, CaseIterable, Sendable {
    case off
    case on
    case auto
}

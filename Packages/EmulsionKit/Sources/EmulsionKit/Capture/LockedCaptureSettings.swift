import EmulsionCore
import Foundation

/// The camera settings handed to the Lock Screen camera, which can't read the app's own.
/// See Packages/EmulsionKit/NOTES.md, "Lock Screen capture".
public struct LockedCaptureSettings: Codable, Equatable, Sendable {
    /// Apple allows 4 KB for `CameraCaptureIntent.appContext`; as base64 in JSON the bytes grow by a third.
    static let maximumEncodedSize = 2_900

    let recipe: Recipe
    let resolution: AppSettings.Resolution

    /// Nil when the recipe is too large to hand over; the Lock Screen camera then uses its defaults.
    public func encoded() -> Data? {
        guard let data = try? JSONEncoder().encode(self), data.count <= Self.maximumEncodedSize else { return nil }
        return data
    }

    public init?(encoded data: Data) {
        guard let settings = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = settings
    }

    init(recipe: Recipe, resolution: AppSettings.Resolution) {
        self.recipe = recipe
        self.resolution = resolution
    }
}

extension AppSettings {
    public var lockedCapture: LockedCaptureSettings { LockedCaptureSettings(recipe: recipe, resolution: resolution) }

    public func apply(_ lockedCapture: LockedCaptureSettings) {
        recipe = lockedCapture.recipe
        resolution = lockedCapture.resolution
    }
}

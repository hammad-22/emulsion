import EmulsionCore
import EmulsionKit
import Foundation

/// What the lab keeps about one photo (MOV-179), outside `PhotoRecord` and the library index.
public struct LabPhotoData: Codable, Hashable, Sendable {
    public var tuning: LabTuning = .approved
    public var slots = LabSlots()
    public var capture: CaptureInfo?
    public var holdMode: LabHoldMode = .original
    /// The look the photo was last left on in the lab (`LabSession.look`), by its ID.
    public var lookID: UUID?

    public init() {}

    public var isEmpty: Bool { self == LabPhotoData() }

    /// Reads any saved data: a missing or unreadable field keeps its default.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        tuning = (try? saved.decodeIfPresent(LabTuning.self, forKey: .tuning)) ?? tuning
        slots = (try? saved.decodeIfPresent(LabSlots.self, forKey: .slots)) ?? slots
        capture = try? saved.decodeIfPresent(CaptureInfo.self, forKey: .capture)
        holdMode = (try? saved.decodeIfPresent(LabHoldMode.self, forKey: .holdMode)) ?? holdMode
        lookID = try? saved.decodeIfPresent(UUID.self, forKey: .lookID)
    }
}

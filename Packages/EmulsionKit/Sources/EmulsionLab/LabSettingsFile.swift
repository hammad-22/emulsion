import EmulsionCore
import EmulsionKit
import Foundation

/// A lab edit with what it was judged on, exported beside an image (MOV-179): the edit, the capture, the look, the
/// app build and the engine's format identifiers. No location or other personal data beyond what `CaptureInfo` holds
/// (its capture time). No format stability: a lab file is read by people and the lab build that wrote it.
public struct LabSettingsFile: Codable, Hashable, Sendable {
    public var edit: LabEdit
    public var capture: CaptureInfo?
    public var look: String?
    public var deviceModel: String
    public var appVersion: String
    public var appBuild: String
    public var recipeFormatVersion: Int
    public var engineModel: String
    public var created: Date

    /// The Exif user comment's limit here: well under what ImageIO writes, and short enough to paste.
    public static let maximumCommentLength = 2000

    public init(edit: LabEdit, capture: CaptureInfo? = nil, look: String? = nil, bundle: Bundle = .main, created: Date = .now) {
        self.edit = edit
        self.capture = capture
        self.look = look
        deviceModel = DeviceModel.identifier
        appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        appBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        recipeFormatVersion = Recipe.formatVersion
        engineModel = edit.adjustments.process.engineModel
        self.created = created
    }

    /// Pretty-printed JSON with sorted keys and ISO 8601 dates.
    public func encoded() throws -> Data {
        try LabCoding.prettyEncoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> LabSettingsFile {
        try LabCoding.decoder.decode(Self.self, from: data)
    }

    /// One line of compact JSON for an export's Exif user comment: the edit, the device model and the build, nothing
    /// about the capture or the person. Always whole JSON within `maximumCommentLength` UTF-8 bytes: when the edit is
    /// too long, only the tuning that differs from approved (`LabReadout.changedTuning`), and if even that is too long,
    /// a pointer to the settings file.
    public func exifComment() -> String {
        let app = "Emulsion lab \(appVersion) (\(appBuild))"
        let candidates: [any Encodable] = [
            Comment(app: app, device: deviceModel, look: look, edit: edit),
            ChangedTuning(app: app, device: deviceModel, look: look, changedTuning: LabReadout.changedTuning(edit)),
        ]
        for candidate in candidates {
            if let data = try? LabCoding.encoder.encode(candidate), data.count <= Self.maximumCommentLength {
                return String(decoding: data, as: UTF8.self)
            }
        }
        return Self.settingsFileOnlyComment
    }

    /// The comment when even the changed tuning doesn't fit.
    static let settingsFileOnlyComment = #"{"settings":"in the settings file"}"#

    private struct Comment: Encodable {
        let app: String
        let device: String
        let look: String?
        let edit: LabEdit
    }

    private struct ChangedTuning: Encodable {
        let app: String
        let device: String
        let look: String?
        let changedTuning: [String]
    }
}

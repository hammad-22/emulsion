import EmulsionKit
import Foundation

/// The JSON the lab's files share (MOV-179): sorted keys, unescaped slashes and ISO 8601 dates.
enum LabCoding {
    /// One line per value: the measurement log and the Exif comment.
    static let encoder = makeEncoder(formatting: [.sortedKeys, .withoutEscapingSlashes])
    /// For people to read: the settings file.
    static let prettyEncoder = makeEncoder(formatting: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static func makeEncoder(formatting: JSONEncoder.OutputFormatting) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = formatting
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

import Foundation
import ImageIO

/// When a photo was taken, with the UTC offset of the clock that says so.
public struct CaptureDate: Codable, Equatable, Sendable {
    public let date: Date
    public let secondsFromGMT: Int

    public var timeZone: TimeZone { TimeZone(secondsFromGMT: secondsFromGMT) ?? .gmt }
}

extension ExportMetadata {
    /// When the source photo was taken; nil without a usable date. Exif's clock has no time zone of its own: `timeZone` is used
    /// when the file has no UTC offset.
    public func captureDate(in timeZone: TimeZone = .current) -> CaptureDate? {
        guard let exif = imageProperties[kCGImagePropertyExifDictionary as String] as? [String: Any],
            let original = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String,
            let parts = original.wholeMatch(of: /(\d{4}):(\d\d):(\d\d) (\d\d):(\d\d):(\d\d)/)?.output
        else { return nil }
        var clock = DateComponents(
            calendar: Calendar(identifier: .gregorian), timeZone: .gmt, year: Int(parts.1), month: Int(parts.2), day: Int(parts.3),
            hour: Int(parts.4), minute: Int(parts.5), second: Int(parts.6))
        // Checked in GMT, which skips no hour in spring. A clock that was never set reads "0000:00:00 00:00:00".
        guard clock.isValidDate else { return nil }
        let offset = exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String
        let zone = offset.flatMap(Self.timeZone) ?? timeZone
        clock.timeZone = zone
        return clock.date.map { CaptureDate(date: $0, secondsFromGMT: zone.secondsFromGMT(for: $0)) }
    }

    private static func timeZone(exifOffset: String) -> TimeZone? {
        guard let parts = exifOffset.wholeMatch(of: /([+-])(\d\d):(\d\d)/)?.output,
            let hours = Int(parts.2), let minutes = Int(parts.3)
        else { return nil }
        let seconds = (hours * 60 + minutes) * 60
        return TimeZone(secondsFromGMT: parts.1 == "-" ? -seconds : seconds)
    }
}

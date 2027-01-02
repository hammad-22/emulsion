import Foundation
import ImageIO
import Testing

@testable import EmulsionCore

struct CaptureDateTests {
    private static let newYork = TimeZone(identifier: "America/New_York")!

    private static func date(_ original: String?, offset: String? = nil) -> CaptureDate? {
        var exif: [String: Any] = [:]
        exif[kCGImagePropertyExifDateTimeOriginal as String] = original
        exif[kCGImagePropertyExifOffsetTimeOriginal as String] = offset
        let properties = [kCGImagePropertyExifDictionary as String: exif]
        return ExportMetadata(sourceProperties: properties, includingLocation: false).captureDate(in: newYork)
    }

    @Test(arguments: [
        ("+09:00", "2019-05-04T06:32:10Z"), ("-05:30", "2019-05-04T21:02:10Z"), (nil, "2019-05-04T19:32:10Z"),
        ("junk", "2019-05-04T19:32:10Z"),
    ])
    func theFilesOffsetWinsOverTheDevicesTimeZone(offset: String?, expected: String) throws {
        #expect(Self.date("2019:05:04 15:32:10", offset: offset)?.date == (try Date(expected, strategy: .iso8601)))
    }

    @Test(arguments: [nil, "", "0000:00:00 00:00:00", "2019:13:40 15:32:10", "2019-05-04 15:32:10"])
    func anUnusableDateIsIgnored(original: String?) {
        #expect(Self.date(original) == nil)
    }

    /// New York's clocks went from 2:00 to 3:00 on 8 March 2026.
    @Test func anHourSkippedInSpringStillCounts() throws {
        #expect(Self.date("2026:03:08 02:30:00")?.date == (try Date("2026-03-08T07:30:00Z", strategy: .iso8601)))
    }
}

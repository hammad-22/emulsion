import CoreImage
import ImageIO
import Testing

@testable import EmulsionCore

/// The lab build's settings comment (MOV-179): adds only `ExifUserComment` on top of the export's metadata.
@Suite struct ExportCommentTests {
    static let comment = #"{"lab":"settings","grain":0.25}"#

    private static func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private static func userComment(_ data: Data) throws -> String? {
        let exif = try properties(data)[kCGImagePropertyExifDictionary] as? [CFString: Any]
        return exif?[kCGImagePropertyExifUserComment] as? String
    }

    @Test(arguments: Renderer.ExportFormat.allCases) func anExportWithoutACommentIsUnchanged(_ format: Renderer.ExportFormat) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let image = try renderer.render(renderer.developer.develop(ExportTests.cameraJPEG()), .neutral)

        let plain = try renderer.export(image, format: format)
        let withNil = try renderer.export(image, format: format, comment: nil)

        #expect(plain == withNil, "byte for byte")
        #expect(try Self.userComment(plain) == nil)
        #expect(try Self.properties(plain)[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test(arguments: Renderer.ExportFormat.allCases) func aCommentIsTheOnlyMetadataAdded(_ format: Renderer.ExportFormat) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let image = try renderer.render(renderer.developer.develop(ExportTests.cameraJPEG()), .neutral)

        let plain = try Self.properties(renderer.export(image, format: format))
        let data = try renderer.export(image, format: format, comment: Self.comment)
        let commented = try Self.properties(data)

        #expect(try Self.userComment(data) == Self.comment)
        #expect(commented[kCGImagePropertyGPSDictionary] == nil, "the source's location is never carried")
        #expect(Set(commented.keys) == Set(plain.keys).union([kCGImagePropertyExifDictionary]))
        let exif = try #require(commented[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let plainExif = plain[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        #expect(Set(exif.keys).subtracting(plainExif.keys) == [kCGImagePropertyExifUserComment])
    }
}

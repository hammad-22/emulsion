import CoreImage
import EmulsionFixtures
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import EmulsionCore

/// Exports read back through ImageIO, independently of the engine (docs/CONSTANTS.md).
@Suite struct ExportTests {
    /// The red is outside sRGB, so a file tagged or converted as sRGB comes back clipped.
    static let patches: [SIMD3<Float>] = [
        SIMD3(0.90, 0.10, 0.10), SIMD3(0.20, 0.80, 0.30), SIMD3(0.15, 0.20, 0.85), SIMD3(0.50, 0.50, 0.50),
    ]
    static let block = 32
    static let width = block * patches.count
    static let height = block

    static let image = Fixtures.image(width: width, height: height, space: Renderer.outputSpace) { x, _ in
        patches[x / block]
    }

    struct Expected: CustomTestStringConvertible, Sendable {
        let format: Renderer.ExportFormat
        let type: UTType
        let bitDepth: Int
        /// Measured worst, 8-bit steps, quality 0.95: JPEG 0.88, HEIC 0.18.
        let tolerance: Double
        var testDescription: String { format.rawValue }
    }

    static let formats = [
        Expected(format: .jpeg, type: .jpeg, bitDepth: 8, tolerance: 1.5),
        Expected(format: .heic, type: .heic, bitDepth: 10, tolerance: 0.5),
    ]

    @Test(arguments: formats) func exportsAreDisplayP3AndKeepTheirValues(_ expected: Expected) throws {
        let data = try EmulsionTestCase.sharedRenderer.export(Self.image, format: expected.format)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))

        #expect(CGImageSourceGetType(source) as String? == expected.type.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyProfileName] as? String == "Display P3")
        #expect(properties[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelRGB as String)
        #expect(properties[kCGImagePropertyDepth] as? Int == expected.bitDepth)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == Self.width)
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == Self.height)
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32
        #expect(orientation == nil || orientation == CGImagePropertyOrientation.up.rawValue)

        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.colorSpace?.name == CGColorSpace.displayP3)
        #expect(decoded.bitsPerComponent == expected.bitDepth)

        let values = Fixtures.encodedFloats(CIImage(cgImage: decoded), space: Renderer.outputSpace)
        for (index, patch) in Self.patches.enumerated() {
            let centre = (Self.height / 2) * Self.width + index * Self.block + Self.block / 2
            let error = values[centre] - SIMD3<Double>(patch)
            let worst = max(abs(error.x), abs(error.y), abs(error.z)) * 255
            #expect(worst <= expected.tolerance, "patch \(index): \(values[centre]) vs \(patch)")
        }
    }

    @Test(arguments: formats) func exportsOfACameraPhotoAreUprightWithoutLocation(_ expected: Expected) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let developed = try renderer.developer.develop(Self.cameraJPEG())
        let data = try renderer.export(renderer.render(developed, .neutral), format: expected.format)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])

        #expect(properties[kCGImagePropertyProfileName] as? String == "Display P3")
        #expect(properties[kCGImagePropertyDepth] as? Int == expected.bitDepth)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32
        #expect(orientation == nil || orientation == CGImagePropertyOrientation.up.rawValue)
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == Self.height, "rotated to portrait once")
        #expect(properties[kCGImagePropertyPixelHeight] as? Int == Self.width)
    }

    @Test(arguments: formats) func exportsPreserveCaptureDateAndCameraEXIFWithGPSOptIn(_ expected: Expected) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let sourceData = try Self.cameraJPEGWithEXIF()
        let developed = try renderer.developer.develop(sourceData)
        let rendered = try renderer.render(developed, .neutral)
        let metadata = ExportMetadata(data: sourceData)

        // Default export: preserves capture date & camera EXIF, strips GPS and stale orientation.
        let withoutGPS = try renderer.export(rendered, format: expected.format, metadata: metadata)
        let propsWithoutGPS = try Self.properties(of: withoutGPS)
        let exif = try #require(propsWithoutGPS[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let tiff = try #require(propsWithoutGPS[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:16 14:30:05")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "-05:00")
        #expect(exif[kCGImagePropertyExifLensModel] as? String == "iPhone 17 Pro back camera 6.765mm f/1.78")
        #expect(exif[kCGImagePropertyExifISOSpeedRatings] as? [Int] == [100])
        #expect(abs(((exif[kCGImagePropertyExifFNumber] as? Double) ?? 0) - 1.78) < 1e-3)
        #expect(tiff[kCGImagePropertyTIFFMake] as? String == "Apple")
        #expect(tiff[kCGImagePropertyTIFFModel] as? String == "iPhone 17 Pro")
        let tiffOrientation = tiff[kCGImagePropertyTIFFOrientation] as? UInt32
        #expect(tiffOrientation == nil || tiffOrientation == CGImagePropertyOrientation.up.rawValue)
        // ExportMetadata itself never carries ExifColorSpace (Core Image's JPEG writer adds its own; tracked in MOV-129).
        #expect(metadata.exif[kCGImagePropertyExifColorSpace as String] == nil)
        #expect(exif[kCGImagePropertyExifUserComment] == nil, "source user comment is not copied")
        #expect(propsWithoutGPS[kCGImagePropertyGPSDictionary] == nil, "GPS must stay off by default")
        #expect(propsWithoutGPS[kCGImagePropertyIPTCDictionary] == nil, "non-whitelisted IPTC is stripped")
        #expect(propsWithoutGPS[kCGImagePropertyExifAuxDictionary] == nil, "non-whitelisted ExifAux is stripped")
        let orientation = propsWithoutGPS[kCGImagePropertyOrientation] as? UInt32
        #expect(orientation == nil || orientation == CGImagePropertyOrientation.up.rawValue)
        #expect(propsWithoutGPS[kCGImagePropertyPixelWidth] as? Int == Self.height, "rotated to portrait once")
        #expect(propsWithoutGPS[kCGImagePropertyPixelHeight] as? Int == Self.width)
        #expect(propsWithoutGPS[kCGImagePropertyProfileName] as? String == "Display P3")

        // Opt-in GPS export: includes GPS alongside date, camera EXIF, and optional lab comment.
        let withGPS = try renderer.export(
            rendered, format: expected.format, comment: "lab-note", metadata: metadata, includeLocation: true)
        let propsWithGPS = try Self.properties(of: withGPS)
        let gps = try #require(propsWithGPS[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        #expect(abs(((gps[kCGImagePropertyGPSLatitude] as? Double) ?? 0) - 51.5) < 1e-4)
        #expect(gps[kCGImagePropertyGPSLatitudeRef] as? String == "N")
        #expect(abs(((gps[kCGImagePropertyGPSImgDirection] as? Double) ?? 0) - 180.0) < 1e-2)
        let exifWithGPS = try #require(propsWithGPS[kCGImagePropertyExifDictionary] as? [CFString: Any])
        #expect(exifWithGPS[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:16 14:30:05")
        #expect(exifWithGPS[kCGImagePropertyExifUserComment] as? String == "lab-note")
    }

    @Test func exportMetadataEmptyStripsAndCorruptInputsFallBackToEmpty() throws {
        #expect(ExportMetadata(data: Data()) == .empty)
        #expect(ExportMetadata(data: Data("not an image".utf8)) == .empty)
        #expect(ExportMetadata(contentsOf: URL(filePath: "/nonexistent/emulsion-missing.jpg")) == .empty)

        let renderer = EmulsionTestCase.sharedRenderer
        let developed = try renderer.developer.develop(Self.cameraJPEGWithEXIF())
        let rendered = try renderer.render(developed, .neutral)

        let stripped = try renderer.export(rendered, format: .jpeg, metadata: .empty)
        let strippedProps = try Self.properties(of: stripped)
        let strippedExif = strippedProps[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(strippedExif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(strippedProps[kCGImagePropertyGPSDictionary] == nil)
    }

    private static func properties(of data: Data) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// Stored landscape, tagged "rotate 90° clockwise to view", with a GPS position.
    static func cameraJPEG() throws -> Data {
        let context = CIContext()
        let scene = try #require(context.createCGImage(Self.image, from: Self.image.extent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let location = [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N"] as CFDictionary
        let metadata =
            [
                kCGImagePropertyGPSDictionary: location,
                kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
            ] as CFDictionary
        CGImageDestinationAddImage(destination, scene, metadata)
        #expect(CGImageDestinationFinalize(destination))
        let written = try #require(CGImageSourceCreateWithData(data, nil))
        let writtenProperties = CGImageSourceCopyPropertiesAtIndex(written, 0, nil) as? [CFString: Any]
        #expect(writtenProperties?[kCGImagePropertyGPSDictionary] != nil, "the fixture must carry a location")
        return data as Data
    }

    /// Camera JPEG carrying capture date, camera EXIF/TIFF, rotated orientation, and GPS location.
    static func cameraJPEGWithEXIF() throws -> Data {
        let context = CIContext()
        let scene = try #require(context.createCGImage(Self.image, from: Self.image.extent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: "2026:11:16 14:30:05",
            kCGImagePropertyExifOffsetTimeOriginal: "-05:00",
            kCGImagePropertyExifExposureTime: 0.004,
            kCGImagePropertyExifFNumber: 1.78,
            kCGImagePropertyExifISOSpeedRatings: [100],
            kCGImagePropertyExifFocalLength: 6.765,
            kCGImagePropertyExifLensModel: "iPhone 17 Pro back camera 6.765mm f/1.78",
            kCGImagePropertyExifColorSpace: 1,
            kCGImagePropertyExifUserComment: "source-comment",
        ]
        let tiff: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "Apple",
            kCGImagePropertyTIFFModel: "iPhone 17 Pro",
            kCGImagePropertyTIFFDateTime: "2026:11:16 14:30:05",
            kCGImagePropertyTIFFOrientation: CGImagePropertyOrientation.right.rawValue,
        ]
        let gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 51.5,
            kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 0.12,
            kCGImagePropertyGPSLongitudeRef: "W",
            kCGImagePropertyGPSImgDirection: 180.0,
            kCGImagePropertyGPSImgDirectionRef: "T",
        ]
        let metadata: [CFString: Any] = [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: tiff,
            kCGImagePropertyGPSDictionary: gps,
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCKeywords: ["private"]],
            kCGImagePropertyExifAuxDictionary: [kCGImagePropertyExifAuxSerialNumber: "SN123"],
            kCGImagePropertyOrientation: CGImagePropertyOrientation.right.rawValue,
        ]
        CGImageDestinationAddImage(destination, scene, metadata as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

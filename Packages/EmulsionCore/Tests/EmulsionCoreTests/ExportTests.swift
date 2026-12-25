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
        /// nil: no tag.
        let exifColorSpace: Int?
        var testDescription: String { format.rawValue }
    }

    static let formats = [
        Expected(format: .jpeg, type: .jpeg, bitDepth: 8, tolerance: 1.5, exifColorSpace: 65535),
        Expected(format: .heic, type: .heic, bitDepth: 10, tolerance: 0.5, exifColorSpace: nil),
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

    @Test(arguments: formats) func exportsKeepTheCaptureDateAndCamera(_ expected: Expected) throws {
        let properties = try Self.exportedProperties(expected.format, includingLocation: false)
        let exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let tiff = try #require(properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])

        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:16 14:30:05")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String == "-05:00")
        #expect(exif[kCGImagePropertyExifLensModel] as? String == "Test lens 6.765mm f/1.78")
        #expect(exif[kCGImagePropertyExifISOSpeedRatings] as? [Int] == [100])
        #expect(abs((exif[kCGImagePropertyExifFNumber] as? Double ?? 0) - 1.78) < 1e-3)
        #expect(tiff[kCGImagePropertyTIFFMake] as? String == "Test make")
        #expect(tiff[kCGImagePropertyTIFFModel] as? String == "Test model")

        #expect(properties[kCGImagePropertyProfileName] as? String == "Display P3")
        for orientation in [properties[kCGImagePropertyOrientation], tiff[kCGImagePropertyTIFFOrientation]] {
            #expect(orientation == nil || orientation as? UInt32 == CGImagePropertyOrientation.up.rawValue)
        }
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == Self.height, "rotated to portrait once")
    }

    @Test(arguments: formats) func exportsLeaveOutEverythingPrivate(_ expected: Expected) throws {
        let properties = try Self.exportedProperties(expected.format, includingLocation: false)
        let exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])

        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        #expect(properties[kCGImagePropertyIPTCDictionary] == nil)
        #expect(properties[kCGImagePropertyExifAuxDictionary] == nil)
        #expect(exif[kCGImagePropertyExifUserComment] == nil)
        #expect(exif[kCGImagePropertyExifBodySerialNumber] == nil)
    }

    @Test(arguments: formats) func exportsCarryTheLocationOnlyOnRequest(_ expected: Expected) throws {
        let properties = try Self.exportedProperties(expected.format, includingLocation: true, comment: "lab-note")
        let gps = try #require(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        let exif = try #require(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])

        #expect(abs((gps[kCGImagePropertyGPSLatitude] as? Double ?? 0) - 51.5) < 1e-4)
        #expect(gps[kCGImagePropertyGPSLatitudeRef] as? String == "N")
        #expect(abs((gps[kCGImagePropertyGPSLongitude] as? Double ?? 0) - 0.12) < 1e-4)
        #expect(gps[kCGImagePropertyGPSLongitudeRef] as? String == "W")
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:16 14:30:05")
        #expect(exif[kCGImagePropertyExifUserComment] as? String == "lab-note")
    }

    /// The image's own properties survive develop and render, so an export told nothing must not write them.
    @Test(arguments: formats) func exportsWithoutMetadataCarryNothingFromTheSource(_ expected: Expected) throws {
        let renderer = EmulsionTestCase.sharedRenderer
        let rendered = try renderer.render(renderer.developer.develop(Self.cameraJPEGWithEXIF()), .neutral)
        let properties = try Self.properties(of: renderer.export(rendered, format: expected.format))
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]

        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
    }

    /// Exif's `ColorSpace` 1 means sRGB: a reader that trusts it over the ICC profile would desaturate the P3 values.
    @Test(arguments: formats) func exportsNeverClaimToBeSRGB(_ expected: Expected) throws {
        let plain = try Self.properties(of: EmulsionTestCase.sharedRenderer.export(Self.image, format: expected.format))
        let withMetadata = try Self.exportedProperties(expected.format, includingLocation: true, comment: "lab-note")

        for properties in [plain, withMetadata] {
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
            #expect(exif?[kCGImagePropertyExifColorSpace] as? Int == expected.exifColorSpace)
        }
    }

    /// ImageIO's RAW reader leaves out the offset the file has, so an app elsewhere would misplace the photo in time.
    @Test func rawFilesKeepTheCaptureTimeZone() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).dng")
        try Self.rawWithCaptureDate().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let type = try #require(CGImageSourceGetType(source) as String?)
        #expect(UTType(type)?.conforms(to: .rawImage) == true, "the fixture must be read as RAW")

        let metadata = ExportMetadata(contentsOf: file, includingLocation: false)

        let exif = try #require(metadata.imageProperties[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:11:16 14:30:05")
        #expect(exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String == "-05:00")
    }

    /// The develop decodes the primary image, so its date is the one to keep.
    @Test func heicFilesUseTheirPrimaryImage() throws {
        let scene = try #require(CIContext().createCGImage(Self.image, from: Self.image.extent))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 2, nil))
        for date in ["2001:01:01 00:00:00", "2026:11:16 14:30:05"] {
            let exif = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: date]]
            CGImageDestinationAddImage(destination, scene, exif as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).heic")
        try Self.markingSecondImagePrimary(data as Data).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let metadata = ExportMetadata(contentsOf: file, includingLocation: false)

        let exif = metadata.imageProperties[kCGImagePropertyExifDictionary as String] as? [String: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:11:16 14:30:05")
    }

    @Test func unreadableFilesHaveNoMetadata() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        try Data("not an image".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(ExportMetadata(contentsOf: file, includingLocation: true).imageProperties.isEmpty)
        let missing = URL(filePath: "/nonexistent/emulsion-missing.jpg")
        #expect(ExportMetadata(contentsOf: missing, includingLocation: true).imageProperties.isEmpty)
    }

    /// ImageIO always writes the first image as primary, so this edits the item ID in the file's `pitm` box
    /// (ISO/IEC 14496-12: a version byte, 3 flag bytes, then a 16-bit ID).
    private static func markingSecondImagePrimary(_ heic: Data) throws -> Data {
        var file = heic
        let box = try #require(file.range(of: Data("pitm".utf8)))
        for item in UInt8(1)...16 {
            file[box.upperBound + 5] = item
            let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
            if CGImageSourceGetPrimaryImageIndex(source) == 1 { return file }
        }
        throw CocoaError(.coderInvalidValue)
    }

    /// The camera file developed, rendered and exported with its own metadata, read back through ImageIO.
    private static func exportedProperties(
        _ format: Renderer.ExportFormat, includingLocation: Bool, comment: String? = nil
    ) throws -> [CFString: Any] {
        let renderer = EmulsionTestCase.sharedRenderer
        let source = try cameraJPEGWithEXIF()
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jpg")
        try source.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return try properties(
            of: renderer.export(
                renderer.render(renderer.developer.develop(source), .neutral), format: format, comment: comment,
                metadata: ExportMetadata(contentsOf: file, includingLocation: includingLocation)))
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
            kCGImagePropertyExifLensModel: "Test lens 6.765mm f/1.78",
            kCGImagePropertyExifColorSpace: 1,
            kCGImagePropertyExifUserComment: "source-comment",
            kCGImagePropertyExifBodySerialNumber: "SN123",
        ]
        let tiff: [CFString: Any] = [
            kCGImagePropertyTIFFMake: "Test make",
            kCGImagePropertyTIFFModel: "Test model",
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

    /// A synthetic DNG laid out like ProRAW: the first directory holds a preview, the camera tags and an Exif directory,
    /// and points to the RAW image's directory. New parts go at the end of the file.
    private static func rawWithCaptureDate() throws -> Data {
        let camera = SyntheticDNG.sRGBCameraFromXYZ
        let neutral = SyntheticDNG.neutral(chromaticity: SyntheticDNG.d65Chromaticity, cameraFromXYZ: camera)
        var file = SyntheticDNG(mosaic: .bayerRGGB, width: 64, height: 64, asShotNeutral: neutral, cameraFromXYZ: camera)
            .data { _, _ in neutral * 0.18 }

        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func entry(tag: UInt16, type: UInt16, count: Int, value: Int) -> Data {
            bytes(tag) + bytes(type) + bytes(UInt32(count)) + bytes(UInt32(value))
        }
        func append(_ data: Data) -> Int {
            if !file.count.isMultiple(of: 2) { file.append(0) }
            defer { file += data }
            return file.count
        }
        func directory(_ entries: [Data]) -> Data {
            bytes(UInt16(entries.count)) + entries.reduce(Data(), +) + bytes(UInt32(0))
        }
        func integer(at offset: Int, size: Int) -> Int {
            file[offset..<offset + size].reversed().reduce(0) { $0 << 8 | Int($1) }
        }

        func tag(of entry: Data) -> Int { Int(entry[0]) | Int(entry[1]) << 8 }

        // TIFF 6.0 and Exif 2.31: 12-byte entries in tag order; type 2 is text, type 4 a 32-bit offset.
        let entrySize = 12
        let texts: [(tag: UInt16, text: String)] = [(0x9003, "2026:11:16 14:30:05"), (0x9011, "-05:00")]
        let exifOffset = append(
            directory(
                texts.map { item in
                    let text = Data(item.text.utf8) + [0]
                    return entry(tag: item.tag, type: 2, count: text.count, value: append(text))
                }))
        let first = integer(at: 4, size: 4)
        var entries = (0..<integer(at: first, size: 2)).map { index in
            Data(file[(first + 2 + index * entrySize)..<(first + 2 + (index + 1) * entrySize)])
        }
        // The camera tags (Make, Model and the DNG tags) move up with the preview; the RAW directory keeps its own.
        entries.removeAll { ![0x010F, 0x0110].contains(tag(of: $0)) && tag(of: $0) < 0xC612 }
        let preview = 16
        let bitsPerSample = append(bytes(UInt16(8)) + bytes(UInt16(8)) + bytes(UInt16(8)))
        let previewPixels = append(Data(count: preview * preview * 3))
        entries += [
            entry(tag: 0x00FE, type: 4, count: 1, value: 1),  // NewSubfileType: preview
            entry(tag: 0x0100, type: 4, count: 1, value: preview),
            entry(tag: 0x0101, type: 4, count: 1, value: preview),
            entry(tag: 0x0102, type: 3, count: 3, value: bitsPerSample),
            entry(tag: 0x0103, type: 3, count: 1, value: 1),  // uncompressed
            entry(tag: 0x0106, type: 3, count: 1, value: 2),  // RGB
            entry(tag: 0x0111, type: 4, count: 1, value: previewPixels),
            entry(tag: 0x0115, type: 3, count: 1, value: 3),
            entry(tag: 0x0116, type: 4, count: 1, value: preview),
            entry(tag: 0x0117, type: 4, count: 1, value: preview * preview * 3),
            entry(tag: 0x014A, type: 4, count: 1, value: first),  // SubIFDs: the RAW image
            entry(tag: 0x8769, type: 4, count: 1, value: exifOffset),
        ]
        entries.sort { tag(of: $0) < tag(of: $1) }
        let newFirst = append(directory(entries))
        file.replaceSubrange(4..<8, with: bytes(UInt32(newFirst)))
        return file
    }
}

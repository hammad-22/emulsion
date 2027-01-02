import Foundation

/// A TIFF laid out like a camera RAW file that isn't a DNG: a small camera-made picture first, a larger image behind it.
/// It copies only the layout; no camera wrote it, and Apple's RAW decoder can't read it.
public struct SyntheticCameraRAW: Sendable {
    public enum ByteOrder: Sendable, CaseIterable { case littleEndian, bigEndian }

    /// Where the larger image's directory is.
    public enum Layout: Sendable, CaseIterable {
        /// In the first directory's SubIFDs, after a reduced-size copy.
        case subdirectory
        /// The next directory in the file.
        case nextDirectory
    }

    /// What the larger image holds.
    public enum Content: Sendable {
        /// Undemosaiced sensor values (CFA, 32803).
        case sensorData
        /// An ordinary grayscale picture (BlackIsZero, 1), as in a multi-page TIFF.
        case picture

        var photometricInterpretation: UInt32 { self == .sensorData ? 32803 : 1 }
    }

    public static let previewSize = (width: 320, height: 240)
    private static let fullSize = (width: 640, height: 480)

    public let byteOrder: ByteOrder
    public let layout: Layout
    public let content: Content
    /// Canon's CR2 signature after the TIFF header, by which ImageIO types the file as RAW.
    public let hasCR2Signature: Bool

    public init(
        byteOrder: ByteOrder = .bigEndian, layout: Layout = .subdirectory, content: Content = .sensorData, hasCR2Signature: Bool = false
    ) {
        self.byteOrder = byteOrder
        self.layout = layout
        self.content = content
        self.hasCR2Signature = hasCR2Signature
    }

    // Room for every directory with its out-of-line values.
    private static let firstDirectory = 16
    private static let directorySpace = 512
    private static let fullDirectory = firstDirectory + directorySpace
    private static let copyDirectory = fullDirectory + directorySpace
    private static let previewPixels = copyDirectory + directorySpace

    public func data() -> Data {
        let preview = [UInt8](repeating: 128, count: Self.previewSize.width * Self.previewSize.height * 3)
        let full = [UInt8](repeating: 32, count: Self.fullSize.width * Self.fullSize.height * 2)
        let pictures = image(Self.previewSize, photometric: 2, samples: 3, bits: 8, pixels: Self.previewPixels)
        let subdirectories = Field(tag: .subIFDs, isLong: true, values: [UInt32(Self.copyDirectory), UInt32(Self.fullDirectory)])

        var file: [UInt8] = Array((byteOrder == .littleEndian ? "II" : "MM").utf8) + bytes(UInt16(42)) + bytes(UInt32(Self.firstDirectory))
        if hasCR2Signature { file += Array("CR".utf8) + [2, 0] + bytes(UInt32(Self.fullDirectory)) }
        append(
            directory(
                pictures + (layout == .subdirectory ? [subdirectories] : []), at: Self.firstDirectory,
                next: layout == .nextDirectory ? Self.fullDirectory : 0),
            to: &file, at: Self.firstDirectory)
        let fullImage = image(
            Self.fullSize, photometric: content.photometricInterpretation, samples: 1, bits: 16, pixels: Self.previewPixels + preview.count)
        append(directory(fullImage, at: Self.fullDirectory), to: &file, at: Self.fullDirectory)
        append(directory(pictures, at: Self.copyDirectory), to: &file, at: Self.copyDirectory)
        append(preview + full, to: &file, at: Self.previewPixels)
        return Data(file)
    }

    private struct Field {
        let tag: TIFFTag
        var isLong = false
        let values: [UInt32]
    }

    /// TIFF 6.0 baseline fields of one uncompressed strip.
    private func image(_ size: (width: Int, height: Int), photometric: UInt32, samples: Int, bits: Int, pixels: Int) -> [Field] {
        [
            Field(tag: .imageWidth, isLong: true, values: [UInt32(size.width)]),
            Field(tag: .imageLength, isLong: true, values: [UInt32(size.height)]),
            Field(tag: .bitsPerSample, values: Array(repeating: UInt32(bits), count: samples)),
            Field(tag: .compression, values: [1]),
            Field(tag: .photometricInterpretation, values: [photometric]),
            Field(tag: .stripOffsets, isLong: true, values: [UInt32(pixels)]),
            Field(tag: .samplesPerPixel, values: [UInt32(samples)]),
            Field(tag: .rowsPerStrip, isLong: true, values: [UInt32(size.height)]),
            Field(tag: .stripByteCounts, isLong: true, values: [UInt32(size.width * size.height * samples * bits / 8)]),
        ]
    }

    /// `fields` in ascending tag order.
    private func directory(_ fields: [Field], at offset: Int, next: Int = 0) -> [UInt8] {
        var entries = bytes(UInt16(fields.count))
        var overflow = [UInt8]()
        let overflowStart = offset + 2 + 12 * fields.count + 4
        for field in fields {
            let payload = field.values.flatMap { field.isLong ? bytes($0) : bytes(UInt16($0)) }
            entries +=
                bytes(field.tag.rawValue) + bytes((field.isLong ? TIFFFieldType.long : .short).rawValue) + bytes(UInt32(field.values.count))
            if payload.count <= 4 {
                entries += payload + Array(repeating: 0, count: 4 - payload.count)
            } else {
                entries += bytes(UInt32(overflowStart + overflow.count))
                overflow += payload + Array(repeating: 0, count: payload.count % 2)
            }
        }
        return entries + bytes(UInt32(next)) + overflow
    }

    private func append(_ part: [UInt8], to file: inout [UInt8], at offset: Int) {
        precondition(file.count <= offset, "TIFF parts overlap")
        file += Array(repeating: 0, count: offset - file.count) + part
    }

    private func bytes(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: byteOrder == .littleEndian ? value.littleEndian : value.bigEndian) { Array($0) }
    }
}

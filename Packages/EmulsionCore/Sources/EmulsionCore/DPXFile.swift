import Foundation

/// A 10-bit R, G, B DPX file of printing density (SMPTE ST 268-1:2014; docs/CONSTANTS.md, "DPXFile").
struct DPXFile {
    private typealias Offset = DPXFormat.Offset

    /// Image data starts on an 8 KB block, as the standard recommends.
    static let imageOffset = 8192
    /// The density of code 1023 the standard gives as the default for 10-bit printing density.
    private static let highQuantity: Float = 2.048

    private(set) var data: Data

    /// The header of a `width` × `height` image; `append` adds its rows from the top.
    init(width: Int, height: Int) {
        let imageLength = width * height * MemoryLayout<UInt32>.size
        data = Data(count: Self.imageOffset)
        data.reserveCapacity(Self.imageOffset + imageLength)
        markUnknownFields()
        write(DPXFormat.magic, at: Offset.magic)
        write(UInt32(Self.imageOffset), at: Offset.imageData)
        write("V2.0", at: Offset.version)
        write(UInt32(Self.imageOffset + imageLength), at: Offset.fileLength)
        write(UInt32(1), at: Offset.dittoKey)  // not a repeat of the previous frame's header
        write(UInt32(DPXFormat.genericHeaderLength), at: Offset.genericHeaderLength)
        write(UInt32(DPXFormat.industryHeaderLength), at: Offset.industryHeaderLength)
        write(UInt32(0), at: Offset.userHeaderLength)
        write("Emulsion", at: Offset.creator)
        write(DPXFormat.leftToRightTopToBottom, at: Offset.orientation)
        write(UInt16(1), at: Offset.elementCount)
        write(UInt32(width), at: Offset.width)
        write(UInt32(height), at: Offset.height)
        write(DPXFormat.unsignedData, at: Offset.dataSign)
        write(UInt32(0), at: Offset.lowCode)
        write(Float(0).bitPattern, at: Offset.lowQuantity)
        write(UInt32(CineonLog.maximumCode), at: Offset.highCode)
        write(Self.highQuantity.bitPattern, at: Offset.highQuantity)
        write(DPXFormat.rgbDescriptor, at: Offset.descriptor)
        write(DPXFormat.Characteristic.printingDensity, at: Offset.transfer)
        write(DPXFormat.Characteristic.printingDensity, at: Offset.colorimetric)
        write(DPXHeader.BitDepth.ten.rawValue, at: Offset.bitDepth)
        write(DPXFormat.filledMethodA, at: Offset.packing)
        write(DPXFormat.noRunLengthEncoding, at: Offset.encoding)
        write(UInt32(Self.imageOffset), at: Offset.elementData)
        write(UInt32(0), at: Offset.endOfLinePadding)
        write(UInt32(0), at: Offset.endOfImagePadding)
        write(UInt32(1), at: Offset.horizontalPixelAspect)
        write(UInt32(1), at: Offset.verticalPixelAspect)
    }

    /// Adds pixels (0…1 signal per channel, code / 1023), one big-endian word each: red, green and blue from the top bit.
    mutating func append(_ pixels: [SIMD4<Float>]) {
        let words = pixels.map { pixel in
            DPXFormat.filledWord(red: Self.code(pixel.x), green: Self.code(pixel.y), blue: Self.code(pixel.z)).bigEndian
        }
        words.withUnsafeBytes { data.append(contentsOf: $0) }
    }

    /// A signal that isn't a number gives code 0.
    private static func code(_ signal: Float) -> UInt32 {
        signal > 0 ? UInt32((min(signal, 1) * Float(CineonLog.maximumCode)).rounded()) : 0
    }

    /// Numbers a writer doesn't know are all ones, those of the seven image elements we don't have included; text,
    /// alignment and reserved space stay zero.
    private mutating func markUnknownFields() {
        let unusedElements = (1..<8).map { Offset.dataSign + 72 * $0 }.map { $0..<$0 + 40 }
        let unknown = [660..<664, 1408..<1432, 1620..<1628, 1636..<1644, 1712..<1732, 1920..<1931, 1932..<1972] + unusedElements
        for range in unknown { data.replaceSubrange(range, with: repeatElement(0xFF, count: range.count)) }
    }

    private mutating func write(_ text: String, at offset: Int) {
        data.replaceSubrange(offset..<offset + text.utf8.count, with: text.utf8)
    }

    private mutating func write(_ value: some FixedWidthInteger, at offset: Int) {
        withUnsafeBytes(of: value.bigEndian) { data.replaceSubrange(offset..<offset + $0.count, with: $0) }
    }
}

import Foundation

/// A 10-bit R, G, B DPX file of printing density (SMPTE ST 268-1:2014; docs/CONSTANTS.md, "DPXFile").
struct DPXFile {
    /// Image data starts on an 8 KB block, as the standard recommends.
    static let imageOffset = 8192
    private static let genericHeaderLength = 1664
    private static let industryHeaderLength = 384
    /// The density of code 1023 the standard gives as the default for 10-bit printing density.
    private static let highQuantity: Float = 2.048

    private(set) var data: Data

    /// The header of a `width` × `height` image; `append` adds its rows from the top.
    init(width: Int, height: Int) {
        let imageLength = width * height * MemoryLayout<UInt32>.size
        data = Data(count: Self.imageOffset)
        data.reserveCapacity(Self.imageOffset + imageLength)
        markUnknownFields()
        write("SDPX", at: 0)
        write(UInt32(Self.imageOffset), at: 4)
        write("V2.0", at: 8)
        write(UInt32(Self.imageOffset + imageLength), at: 16)
        write(UInt32(1), at: 20)  // not a repeat of the previous frame's header
        write(UInt32(Self.genericHeaderLength), at: 24)
        write(UInt32(Self.industryHeaderLength), at: 28)
        write(UInt32(0), at: 32)  // no user-defined header
        write("Emulsion", at: 160)
        write(UInt16(0), at: 768)  // left to right, top to bottom
        write(UInt16(1), at: 770)  // image elements
        write(UInt32(width), at: 772)
        write(UInt32(height), at: 776)
        write(UInt32(0), at: 780)  // unsigned
        write(UInt32(0), at: 784)
        write(Float(0).bitPattern, at: 788)
        write(UInt32(CineonLog.maximumCode), at: 792)
        write(Self.highQuantity.bitPattern, at: 796)
        data[800] = 50  // R, G, B
        data[801] = 1  // transfer: printing density
        data[802] = 1  // colorimetric: printing density
        data[803] = 10  // bits
        write(UInt16(1), at: 804)  // filled to 32-bit words, method A
        write(UInt16(0), at: 806)  // not run-length encoded
        write(UInt32(Self.imageOffset), at: 808)
        write(UInt32(0), at: 812)
        write(UInt32(0), at: 816)
        write(UInt32(1), at: 1628)  // square pixels
        write(UInt32(1), at: 1632)
    }

    /// Adds pixels (0…1 signal per channel, code / 1023), one big-endian word each: red, green and blue from the top bit.
    mutating func append(_ pixels: [SIMD4<Float>]) {
        let words = pixels.map { pixel in
            (Self.code(pixel.x) << 22 | Self.code(pixel.y) << 12 | Self.code(pixel.z) << 2).bigEndian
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
        let unusedElements = (1..<8).map { 780 + 72 * $0 }.map { $0..<$0 + 40 }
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

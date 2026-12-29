import Foundation

/// A DPX file laid out from the byte offsets in SMPTE ST 268-1:2014, independently of `DPXFormat`.
struct SyntheticDPX {
    var isBigEndian = true
    var width: UInt32 = 3
    var height: UInt32 = 2
    var orientation: UInt16 = 0
    var elementCount: UInt16 = 1
    var dataSign: UInt32 = 0
    var descriptor: UInt8 = 50
    var transfer: UInt8 = 13
    var colorimetric: UInt8 = 13
    var bitDepth: UInt8 = 10
    var packing: UInt16 = 1
    var encoding: UInt16 = 0
    var imageOffset: UInt32 = 2048
    var elementOffset: UInt32 = 2048
    var endOfLinePadding: UInt32 = 0
    var image: [UInt8] = []

    /// Three 10-bit codes in one word, red in the top bits.
    func filledWord(_ code: SIMD3<UInt16>) -> [UInt8] {
        integer(UInt32(code.x) << 22 | UInt32(code.y) << 12 | UInt32(code.z) << 2)
    }

    func samples(_ code: SIMD3<UInt16>) -> [UInt8] { integer(code.x) + integer(code.y) + integer(code.z) }

    var data: Data {
        var bytes = [UInt8](repeating: 0, count: 2048)
        func write(_ value: [UInt8], at offset: Int) { bytes.replaceSubrange(offset..<offset + value.count, with: value) }
        write(Array((isBigEndian ? "SDPX" : "XPDS").utf8), at: 0)
        write(integer(imageOffset), at: 4)
        write(integer(orientation), at: 768)
        write(integer(elementCount), at: 770)
        write(integer(width), at: 772)
        write(integer(height), at: 776)
        write(integer(dataSign), at: 780)
        write([descriptor, transfer, colorimetric, bitDepth], at: 800)
        write(integer(packing), at: 804)
        write(integer(encoding), at: 806)
        write(integer(elementOffset), at: 808)
        write(integer(endOfLinePadding), at: 812)
        return Data(bytes + image)
    }

    private func integer(_ value: some FixedWidthInteger) -> [UInt8] {
        withUnsafeBytes(of: isBigEndian ? value.bigEndian : value.littleEndian) { Array($0) }
    }
}

import Foundation

/// The code values of an R, G, B film scan stored as DPX, exactly as written: 10-bit filled (method A) or 16-bit, in either
/// byte order. ImageIO has no DPX type. No render uses it yet (MOV-215).
struct DPXImage: Sendable {
    let header: DPXHeader
    /// Row by row from the top left.
    let codes: [SIMD3<UInt16>]

    init(_ data: Data) throws {
        (header, codes) = try data.withUnsafeBytes { bytes in
            let header = try DPXHeader(bytes)
            return (header, Self.codes(bytes, header))
        }
    }

    /// Whether the header says the codes are ADX. Only a hint: scanners may not fill the field in, so a person can overrule it.
    var isMarkedADX: Bool {
        header.transfer == DPXFormat.Characteristic.adx && header.colorimetric == DPXFormat.Characteristic.adx
    }

    /// The ADX encoding of this bit depth, for codes that are ADX.
    var adxEncoding: ADXEncoding { header.bitDepth == .ten ? .adx10 : .adx16 }

    private static func codes(_ bytes: UnsafeRawBufferPointer, _ header: DPXHeader) -> [SIMD3<UInt16>] {
        var codes = [SIMD3<UInt16>]()
        codes.reserveCapacity(header.width * header.height)
        for row in 0..<header.height {
            let rowStart = header.imageOffset + row * header.rowStride
            for column in 0..<header.width {
                codes.append(pixel(bytes, at: rowStart + column * header.bitDepth.bytesPerPixel, header))
            }
        }
        return codes
    }

    private static func pixel(_ bytes: UnsafeRawBufferPointer, at offset: Int, _ header: DPXHeader) -> SIMD3<UInt16> {
        switch header.bitDepth {
        case .ten:
            return DPXFormat.codes(filledWord: bytes.integer(UInt32.self, at: offset, isBigEndian: header.isBigEndian))
        case .sixteen:
            func sample(_ channel: Int) -> UInt16 {
                bytes.integer(UInt16.self, at: offset + channel * MemoryLayout<UInt16>.size, isBigEndian: header.isBigEndian)
            }
            return SIMD3(sample(0), sample(1), sample(2))
        }
    }
}

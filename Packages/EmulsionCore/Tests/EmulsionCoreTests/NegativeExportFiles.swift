import Foundation
import simd

@testable import EmulsionCore

/// A DPX file read from its bytes by SMPTE ST 268-1:2014's offsets, independently of `DPXFile`.
struct ParsedDPX {
    let bytes: [UInt8]
    let width, height: Int
    /// 10-bit codes, top row first.
    let codes: [SIMD3<Double>]

    init(_ data: Data) {
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> Int { bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        (self.bytes, width, height) = (bytes, u32(772), u32(776))
        let start = u32(4)
        codes = (0..<width * height).map { pixel in
            let word = u32(start + pixel * 4)
            return SIMD3(Double(word >> 22 & 1023), Double(word >> 12 & 1023), Double(word >> 2 & 1023))
        }
    }

    func u32(_ offset: Int) -> UInt32 { bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) } }
    func u16(_ offset: Int) -> UInt32 { bytes[offset..<offset + 2].reduce(0) { $0 << 8 | UInt32($1) } }
    func text(_ offset: Int, _ length: Int) -> String {
        String(decoding: bytes[offset..<offset + length].prefix { $0 != 0 }, as: UTF8.self)
    }
}

/// A `.cube` file read back and applied the way a grading tool does, by trilinear interpolation.
struct ParsedCube {
    let size: Int
    let values: [SIMD3<Double>]

    init(_ data: Data) {
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        size = lines.firstNonNil { $0.hasPrefix("LUT_3D_SIZE ") ? Int($0.dropFirst(12)) : nil } ?? 0
        values = lines.filter { $0.first?.isNumber == true || $0.first == "-" }.map { line in
            let v = line.split(separator: " ").compactMap { Double($0) }
            return SIMD3(v[0], v[1], v[2])
        }
    }

    func value(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Double> { values[(b * size + g) * size + r] }

    /// The output for a 10-bit code.
    func apply(_ code: SIMD3<Double>) -> SIMD3<Double> {
        let position = code / 1023 * Double(size - 1)
        let low = SIMD3((0..<3).map { min(size - 2, Int(position[$0])) })
        let t = position - SIMD3(Double(low.x), Double(low.y), Double(low.z))
        var sum = SIMD3<Double>.zero
        for corner in 0..<8 {
            let o = SIMD3(corner & 1, corner >> 1 & 1, corner >> 2)
            let weights = (0..<3).map { o[$0] == 1 ? t[$0] : 1 - t[$0] }
            sum += weights.reduce(1, *) * value(low.x + o.x, low.y + o.y, low.z + o.z)
        }
        return sum
    }
}

extension Sequence {
    fileprivate func firstNonNil<T>(_ transform: (Element) -> T?) -> T? { lazy.compactMap(transform).first }
}

import Compression
import Foundation

/// File layout: magic, format version (UInt16 LE), header length (UInt32 LE), JSON header, then the cells as
/// zlib-compressed UInt16 LE values (stops in 1/4096 stop, lower-bound share in 1/65535), then the lower-bound
/// ceiling's stops per cell when the header says the map has one.
extension HighlightEnergyMap {
    private static let magic = Data("EHEM".utf8)
    private static let formatVersion: UInt16 = 1
    /// 15 stops × 4096 = 61 440 fits in a UInt16.
    private static let stopsQuantum = 4096.0
    private static let shareQuantum = Double(UInt16.max)
    private static let versionBytes = MemoryLayout<UInt16>.size
    private static let headerLengthBytes = MemoryLayout<UInt32>.size
    /// Largest measured image edge a file may claim: past any camera's, and far from integer overflow.
    private static let maxImageEdge = 1 << 20
    /// The JSON header is about 300 bytes; generous slack for its fields' longest values.
    private static let maxHeaderBytes = 4096
    /// The largest payload a map can have: `maxLongEdge`² cells × (channels + the ceiling plane) × 2 bytes.
    private static let maxPayloadBytes = maxLongEdge * maxLongEdge * (channels + 1) * 2
    /// zlib's `compressBound`: the most deflate can grow incompressible data.
    private static let maxCompressedPayloadBytes =
        maxPayloadBytes + maxPayloadBytes >> 12 + maxPayloadBytes >> 14 + maxPayloadBytes >> 25 + 13
    /// Larger files are rejected before anything is read or decompressed.
    static let maxEncodedBytes = magic.count + versionBytes + headerLengthBytes + maxHeaderBytes + maxCompressedPayloadBytes

    private struct Header: Codable {
        let width: Int
        let height: Int
        let imageWidth: Int
        let imageHeight: Int
        let source: Source
        let ceilingStops: Double
        let clippedShare: Double
        let lowerBoundShare: Double
        let unmatchedShare: Double
        /// Absent (nil) in maps without a ceiling, so their files are unchanged.
        let hasLowerBoundCeiling: Bool?
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let header = try encoder.encode(
            Header(
                width: width, height: height, imageWidth: imageWidth, imageHeight: imageHeight, source: source,
                ceilingStops: ceilingStops, clippedShare: clippedShare, lowerBoundShare: lowerBoundShare,
                unmatchedShare: unmatchedShare, hasLowerBoundCeiling: lowerBoundCeilingStops == nil ? nil : true))
        var payload = Data(capacity: (values.count + (lowerBoundCeilingStops?.count ?? 0)) * 2)
        func append(_ value: Float, quantum: Double) {
            let code = UInt16(min(Double(UInt16.max), max(0, (Double(value) * quantum).rounded())))
            payload.append(contentsOf: withUnsafeBytes(of: code.littleEndian, Array.init))
        }
        for (i, value) in values.enumerated() {
            append(value, quantum: i % Self.channels == Self.channels - 1 ? Self.shareQuantum : Self.stopsQuantum)
        }
        for value in lowerBoundCeilingStops ?? [] { append(value, quantum: Self.stopsQuantum) }
        var data = Self.magic
        data.append(contentsOf: withUnsafeBytes(of: Self.formatVersion.littleEndian, Array.init))
        data.append(contentsOf: withUnsafeBytes(of: UInt32(header.count).littleEndian, Array.init))
        data.append(header)
        data.append(try (payload as NSData).compressed(using: .zlib) as Data)
        return data
    }

    public init(encoded data: Data) throws {
        guard data.count <= Self.maxEncodedBytes else { throw EmulsionError.unreadableHighlightEnergyMap }
        let bytes = [UInt8](data)
        let headerStart = Self.magic.count + Self.versionBytes + Self.headerLengthBytes
        guard bytes.count > headerStart, Data(bytes.prefix(Self.magic.count)) == Self.magic,
            Self.littleEndian(bytes, at: Self.magic.count, count: Self.versionBytes) == UInt64(Self.formatVersion)
        else { throw EmulsionError.unreadableHighlightEnergyMap }
        let headerLength = Int(Self.littleEndian(bytes, at: Self.magic.count + Self.versionBytes, count: Self.headerLengthBytes))
        let payloadStart = headerStart + headerLength
        guard headerLength <= Self.maxHeaderBytes, payloadStart < bytes.count,
            let header = try? JSONDecoder().decode(Header.self, from: Data(bytes[headerStart..<payloadStart])),
            (1...Self.maxLongEdge).contains(header.width), (1...Self.maxLongEdge).contains(header.height),
            header.ceilingStops.isFinite, (0...1).contains(header.clippedShare), (0...1).contains(header.lowerBoundShare),
            (0...1).contains(header.unmatchedShare),
            (1...Self.maxImageEdge).contains(header.imageWidth), (1...Self.maxImageEdge).contains(header.imageHeight),
            Self.gridSize(imageWidth: header.imageWidth, imageHeight: header.imageHeight) == (header.width, header.height),
            let codes = Self.decompressed(
                bytes[payloadStart...],
                count: header.width * header.height * (Self.channels + (header.hasLowerBoundCeiling == true ? 1 : 0)) * 2)
        else { throw EmulsionError.unreadableHighlightEnergyMap }
        let valueCount = header.width * header.height * Self.channels
        func value(_ i: Int, quantum: Double) -> Float { Float(Double(Self.littleEndian(codes, at: i * 2, count: 2)) / quantum) }
        let values = (0..<valueCount).map { i in
            value(i, quantum: i % Self.channels == Self.channels - 1 ? Self.shareQuantum : Self.stopsQuantum)
        }
        let ceiling =
            header.hasLowerBoundCeiling == true
            ? (valueCount..<valueCount + header.width * header.height).map { value($0, quantum: Self.stopsQuantum) } : nil
        guard (values + (ceiling ?? [])).allSatisfy({ $0 <= Float(Self.maxStops) }) else {
            throw EmulsionError.unreadableHighlightEnergyMap
        }
        self.init(
            width: header.width, height: header.height, imageWidth: header.imageWidth, imageHeight: header.imageHeight,
            values: values, source: header.source, ceilingStops: header.ceilingStops, clippedShare: header.clippedShare,
            lowerBoundShare: header.lowerBoundShare, unmatchedShare: header.unmatchedShare, lowerBoundCeilingStops: ceiling)
    }

    /// Exactly `count` bytes inflated from raw deflate (the format `NSData`'s `.zlib` writes), or nil. Never inflates
    /// past `count` + 1 bytes, so a payload claiming more can't expand without bound.
    private static func decompressed(_ compressed: ArraySlice<UInt8>, count: Int) -> [UInt8]? {
        guard !compressed.isEmpty else { return nil }
        var output = [UInt8](repeating: 0, count: count + 1)
        let written = compressed.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress else { return 0 }
                return compression_decode_buffer(
                    destinationBase, destination.count, sourceBase, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == count else { return nil }
        output.removeLast()
        return output
    }

    private static func littleEndian(_ bytes: [UInt8], at offset: Int, count: Int) -> UInt64 {
        (0..<count).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) }
    }
}

import Foundation

/// Finds undemosaiced or unrendered sensor data in a TIFF-based file from its directories, without decoding pixels.
/// ImageIO reports only the first picture of a file it types as TIFF, so a RAW image behind a preview needs this (MOV-223).
enum TIFFSensorData {
    /// Whether any directory of `data`, the SubIFDs included, is a CFA or LinearRaw image. An ordinary TIFF has neither,
    /// however many pages or reduced-size copies it holds. False for files that aren't TIFF or can't be followed.
    static func isPresent(in data: Data) -> Bool {
        guard let file = TIFFFile(data), let first = file.uint32(at: 4) else { return false }
        var pending = [Int(first)]
        var visited = Set<Int>()
        while let offset = pending.popLast(), visited.count < maxDirectories {
            guard offset != 0, visited.insert(offset).inserted, let directory = file.directory(at: offset) else { continue }
            if directory.isSensorData { return true }
            pending += [directory.next] + directory.subdirectories
        }
        return false
    }

    /// Camera files have a handful; the bound keeps a damaged or very long file from being walked at length.
    private static let maxDirectories = 64
}

/// Bounds-checked reads of a TIFF 6.0 file in its own byte order.
private struct TIFFFile {
    struct Directory {
        var isSensorData = false
        var subdirectories: [Int] = []
        var next = 0
    }

    private static let magicNumber: UInt16 = 42
    private static let entrySize = 12
    private static let photometricInterpretation: UInt16 = 262
    /// SubIFDs (TIFF Technical Note 1).
    private static let subdirectories: UInt16 = 330
    private static let maxSubdirectories = 16

    private let data: Data
    private let isBigEndian: Bool

    init?(_ data: Data) {
        switch Array(data.prefix(2)) {
        case Array("II".utf8): isBigEndian = false
        case Array("MM".utf8): isBigEndian = true
        default: return nil
        }
        self.data = data
        guard uint16(at: 2) == Self.magicNumber else { return nil }
    }

    func directory(at offset: Int) -> Directory? {
        guard let count = uint16(at: offset).map(Int.init) else { return nil }
        var directory = Directory()
        for index in 0..<count {
            let entry = offset + 2 + index * Self.entrySize
            guard let tag = uint16(at: entry), let valueCount = uint32(at: entry + 4), let value = uint32(at: entry + 8) else {
                return directory
            }
            switch tag {
            case Self.photometricInterpretation:
                directory.isSensorData = uint16(at: entry + 8).flatMap(DNGColorMetadata.Photometric.init) != nil
            case Self.subdirectories where valueCount == 1:
                directory.subdirectories = [Int(value)]
            case Self.subdirectories:
                let listed = min(Int(valueCount), Self.maxSubdirectories)
                directory.subdirectories = (0..<listed).compactMap { uint32(at: Int(value) + 4 * $0).map(Int.init) }
            default: break
            }
        }
        directory.next = uint32(at: offset + 2 + count * Self.entrySize).map(Int.init) ?? 0
        return directory
    }

    func uint32(at offset: Int) -> UInt32? { integer(at: offset) }

    private func uint16(at offset: Int) -> UInt16? { integer(at: offset) }

    private func integer<Value: FixedWidthInteger>(at offset: Int) -> Value? {
        let size = MemoryLayout<Value>.size
        guard offset >= 0, offset <= data.count - size else { return nil }
        let start = data.startIndex + offset
        let bytes = data[start..<(start + size)]
        return isBigEndian
            ? bytes.reduce(0) { $0 << 8 | Value($1) }
            : bytes.reversed().reduce(0) { $0 << 8 | Value($1) }
    }
}

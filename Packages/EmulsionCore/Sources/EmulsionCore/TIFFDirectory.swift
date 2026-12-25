import Foundation

/// The tags in the first directory of a classic TIFF file, read from its bytes (TIFF 6.0, section 2).
struct TIFFDirectory {
    /// DNG 1.7.1.0: every DNG carries DNGVersion in its first directory.
    static let dngVersionTag: UInt16 = 50706

    let tags: Set<UInt16>

    /// Nil for anything that isn't a complete classic TIFF directory, BigTIFF included.
    init?(_ data: Data) {
        let bigEndian: Bool
        switch Array(data.prefix(2)) {
        case Array("II".utf8): bigEndian = false
        case Array("MM".utf8): bigEndian = true
        default: return nil
        }
        func integer(at offset: Int, length: Int) -> Int? {
            guard offset + length <= data.count else { return nil }
            let field = data[(data.startIndex + offset)..<(data.startIndex + offset + length)]
            return (bigEndian ? Array(field) : field.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        guard integer(at: 2, length: 2) == Self.classicMagic, let start = integer(at: 4, length: 4),
            let count = integer(at: start, length: 2)
        else { return nil }
        var tags: Set<UInt16> = []
        for entry in 0..<count {
            guard let tag = integer(at: start + 2 + entry * Self.entryLength, length: 2) else { return nil }
            tags.insert(UInt16(tag))
        }
        self.tags = tags
    }

    private static let classicMagic = 42
    private static let entryLength = 12
}

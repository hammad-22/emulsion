import Foundation
import Testing

@testable import EmulsionCore

struct DPXImageTests {
    /// Three columns, two rows; every channel differs.
    static let tenBitCodes: [SIMD3<UInt16>] = [
        SIMD3(95, 445, 685), SIMD3(0, 1023, 512), SIMD3(1023, 0, 1), SIMD3(1, 2, 3), SIMD3(700, 300, 100), SIMD3(512, 511, 1022),
    ]
    static let sixteenBitCodes: [SIMD3<UInt16>] = [
        SIMD3(1520, 7120, 10960), SIMD3(0, 65535, 255), SIMD3(256, 1, 32768), SIMD3(1, 2, 3), SIMD3(65535, 0, 4660), SIMD3(9, 8, 7),
    ]

    static func tenBit(isBigEndian: Bool = true) -> SyntheticDPX {
        var file = SyntheticDPX(isBigEndian: isBigEndian)
        file.image = tenBitCodes.flatMap(file.filledWord)
        return file
    }

    /// Rows of three 6-byte pixels, each followed by `padding` bytes that must be skipped.
    static func sixteenBit(isBigEndian: Bool = true, padding: Int = 2) -> SyntheticDPX {
        var file = SyntheticDPX(isBigEndian: isBigEndian, bitDepth: 16, packing: 0)
        let skipped = [UInt8](repeating: 0xAA, count: padding)
        file.image =
            sixteenBitCodes[0..<3].flatMap(file.samples) + skipped + sixteenBitCodes[3..<6].flatMap(file.samples) + skipped
        return file
    }

    /// Written out by hand: 95 << 22 | 445 << 12 | 685 << 2, then 0, 1023, 512.
    static let handWrittenWords: [(Bool, [UInt8])] = [
        (true, [0x17, 0xDB, 0xDA, 0xB4, 0x00, 0x3F, 0xF8, 0x00]),
        (false, [0xB4, 0xDA, 0xDB, 0x17, 0x00, 0xF8, 0x3F, 0x00]),
    ]

    @Test(arguments: handWrittenWords)
    func readsHandWrittenWords(_ isBigEndian: Bool, _ words: [UInt8]) throws {
        let file = SyntheticDPX(isBigEndian: isBigEndian, width: 2, height: 1, image: words)
        #expect(try DPXImage(file.data).codes == [SIMD3(95, 445, 685), SIMD3(0, 1023, 512)])
    }

    @Test(arguments: [true, false])
    func readsTenBitRows(_ isBigEndian: Bool) throws {
        let image = try DPXImage(Self.tenBit(isBigEndian: isBigEndian).data)
        #expect(image.header.width == 3)
        #expect(image.header.height == 2)
        #expect(image.codes == Self.tenBitCodes)
        #expect(image.adxEncoding == .adx10)
    }

    /// 18-byte rows end on a 32-bit word, whether or not the header counts the two bytes that takes.
    @Test(arguments: [true, false], [0, 2, UInt32.max])
    func readsSixteenBitRows(_ isBigEndian: Bool, _ declaredPadding: UInt32) throws {
        var file = Self.sixteenBit(isBigEndian: isBigEndian)
        file.endOfLinePadding = declaredPadding
        let image = try DPXImage(file.data)
        #expect(image.codes == Self.sixteenBitCodes)
        #expect(image.adxEncoding == .adx16)
    }

    @Test func skipsDeclaredRowPadding() throws {
        var file = Self.sixteenBit(padding: 6)
        file.endOfLinePadding = 6
        #expect(try DPXImage(file.data).codes == Self.sixteenBitCodes)
    }

    @Test func lastRowMayLackItsPadding() throws {
        #expect(try DPXImage(Self.sixteenBit().data.dropLast(2)).codes == Self.sixteenBitCodes)
    }

    @Test(arguments: [0, UInt32.max])
    func missingElementOffsetFallsBackToTheFileHeader(_ elementOffset: UInt32) throws {
        var file = Self.tenBit()
        file.elementOffset = elementOffset
        #expect(try DPXImage(file.data).codes == Self.tenBitCodes)
    }

    @Test func aMatteIsIgnored() throws {
        var file = Self.tenBit()
        file.elementCount = 2
        #expect(try DPXImage(file.data).codes == Self.tenBitCodes)
    }

    @Test func readsASliceOfALargerBuffer() throws {
        let slice = (Data([1, 2, 3]) + Self.tenBit().data).dropFirst(3)
        #expect(try DPXImage(slice).codes == Self.tenBitCodes)
    }

    /// The writer's file keeps every code, and its Cineon density is not taken for ADX.
    @Test func readsTheNegativeExport() throws {
        var file = DPXFile(width: 3, height: 2)
        file.append(Self.tenBitCodes.map { SIMD4(SIMD3<Float>($0) / 1023, 1) })
        let image = try DPXImage(file.data)
        #expect(image.header.width == 3)
        #expect(image.header.height == 2)
        #expect(image.codes == Self.tenBitCodes)
        #expect(!image.isMarkedADX)
    }

    @Test(arguments: [(13, 13, true), (13, 1, false), (1, 13, false), (1, 1, false)] as [(UInt8, UInt8, Bool)])
    func bothHeaderFieldsMarkADX(_ transfer: UInt8, _ colorimetric: UInt8, _ isMarked: Bool) throws {
        var file = Self.tenBit()
        (file.transfer, file.colorimetric) = (transfer, colorimetric)
        #expect(try DPXImage(file.data).isMarkedADX == isMarked)
    }

    @Test func decodesToDensityAboveTheBase() throws {
        let image = try DPXImage(Self.tenBit().data)
        let density = image.adxEncoding.density(code: image.codes[0])
        #expect(ADXEncodingTests.isClose(density, SIMD3(0, 350 / 460.0, 590 / 475.0)))
    }

    struct Damage: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let apply: @Sendable (inout SyntheticDPX) -> Void

        init(_ name: String, _ apply: @escaping @Sendable (inout SyntheticDPX) -> Void) {
            (testDescription, self.apply) = (name, apply)
        }
    }

    static let damages = [
        Damage("no columns") { $0.width = 0 },
        Damage("no rows") { $0.height = 0 },
        Damage("one row too many") { $0.height += 1 },
        Damage("largest size") { ($0.width, $0.height) = (.max, .max) },
        Damage("largest height") { ($0.width, $0.height) = (1, .max) },
        Damage("padding past the end") { $0.endOfLinePadding = .max - 1 },
        Damage("image past the end") { $0.elementOffset = .max - 1 },
        Damage("image inside the header") { $0.elementOffset = 4 },
        Damage("no image offset") { ($0.imageOffset, $0.elementOffset) = (0, 0) },
        Damage("last byte missing") { $0.image.removeLast() },
        Damage("no elements") { $0.elementCount = 0 },
        Damage("three elements") { $0.elementCount = 3 },
        Damage("bottom row first") { $0.orientation = 2 },
        Damage("signed samples") { $0.dataSign = 1 },
        Damage("one channel") { $0.descriptor = 6 },
        Damage("12-bit") { $0.bitDepth = 12 },
        Damage("10-bit without filling") { $0.packing = 0 },
        Damage("10-bit method B") { $0.packing = 2 },
        Damage("run-length encoded") { $0.encoding = 1 },
    ]

    static func expectUnreadable(_ data: Data) {
        #expect {
            try DPXImage(data)
        } throws: { error in
            guard case .unreadableScan = error as? EmulsionError else { return false }
            return true
        }
    }

    @Test(arguments: damages)
    func damagedFileIsRejected(_ damage: Damage) {
        var file = Self.tenBit()
        damage.apply(&file)
        Self.expectUnreadable(file.data)
    }

    @Test func anyTruncationIsRejected() {
        let data = Self.tenBit().data
        for length in [0, 3, 4, 815, 1663, 1664, 2047, 2048, data.count - 1] { Self.expectUnreadable(data.prefix(length)) }
    }

    @Test func otherFilesAreRejected() {
        Self.expectUnreadable(Data(repeating: 0, count: 4096))
        Self.expectUnreadable(Data(repeating: 0xFF, count: 4096))
    }

    /// Any header byte may be hostile: the reader must return an image of the size it claims or throw, never trap.
    @Test(arguments: [0x00, 0x01, 0x7F, 0xFF] as [UInt8])
    func corruptHeaderBytesNeverTrap(_ value: UInt8) {
        let data = Self.tenBit().data
        for offset in Array(0..<8) + Array(768..<816) {
            var corrupt = data
            corrupt[offset] = value
            guard let image = try? DPXImage(corrupt) else { continue }
            #expect(image.codes.count == image.header.width * image.header.height)
        }
    }

    @Test func rejectionKeepsItsReasonOutOfTheAlertText() {
        let error = EmulsionError.unreadableScan("The file is not a DPX file.")
        #expect(error.failureReason == "The file is not a DPX file.")
        #expect(error.errorDescription == "This film scan can't be read.")
    }
}

import Foundation

/// The header fields of an R, G, B DPX file. Scan files are untrusted, so a header exists only when the file is a kind
/// Emulsion reads and holds every pixel the header promises.
struct DPXHeader: Sendable {
    enum BitDepth: UInt8, Sendable {
        case ten = 10
        case sixteen = 16

        var bytesPerPixel: Int { self == .ten ? 4 : 6 }
    }

    let isBigEndian: Bool
    let width: Int
    let height: Int
    let bitDepth: BitDepth
    let transfer: UInt8
    let colorimetric: UInt8
    let imageOffset: Int
    /// Bytes from one row's start to the next.
    let rowStride: Int

    init(_ bytes: UnsafeRawBufferPointer) throws {
        func require(_ condition: Bool, _ reason: String) throws {
            guard condition else { throw EmulsionError.unreadableScan(reason) }
        }
        try require(bytes.count >= DPXFormat.genericHeaderLength, "The file is shorter than a DPX header.")
        isBigEndian = bytes.integer(UInt32.self, at: DPXFormat.Offset.magic, isBigEndian: true) == DPXFormat.magic
        let reader = DPXFieldReader(bytes: bytes, isBigEndian: isBigEndian)
        try require(reader.uint32(DPXFormat.Offset.magic) == DPXFormat.magic, "The file is not a DPX file.")

        try require(
            reader.uint16(DPXFormat.Offset.orientation) == DPXFormat.leftToRightTopToBottom,
            "Only images stored left to right, top to bottom are supported.")
        // A second element is a matte (ST 268-1 Table 7), which is ignored.
        try require((1...2).contains(reader.uint16(DPXFormat.Offset.elementCount)), "Only one image and a matte are supported.")
        try require(reader.uint32(DPXFormat.Offset.dataSign) == DPXFormat.unsignedData, "Signed samples are not supported.")
        try require(reader.uint8(DPXFormat.Offset.descriptor) == DPXFormat.rgbDescriptor, "Only R, G, B images are supported.")
        try require(
            reader.uint16(DPXFormat.Offset.encoding) == DPXFormat.noRunLengthEncoding, "Run-length encoding is not supported.")
        guard let bitDepth = BitDepth(rawValue: reader.uint8(DPXFormat.Offset.bitDepth)) else {
            throw EmulsionError.unreadableScan("Only 10-bit and 16-bit samples are supported.")
        }
        // 16-bit samples fill their words, so every packing method stores them alike.
        try require(
            bitDepth == .sixteen || reader.uint16(DPXFormat.Offset.packing) == DPXFormat.filledMethodA,
            "10-bit samples must be filled to 32-bit words by method A.")

        width = Int(reader.uint32(DPXFormat.Offset.width))
        height = Int(reader.uint32(DPXFormat.Offset.height))
        try require(width > 0 && height > 0, "The image is empty.")

        let elementOffset = reader.uint32(DPXFormat.Offset.elementData)
        let hasElementOffset = elementOffset != 0 && elementOffset != DPXFormat.undefined
        imageOffset = Int(hasElementOffset ? elementOffset : reader.uint32(DPXFormat.Offset.imageData))
        try require(imageOffset >= DPXFormat.genericHeaderLength, "The image data overlaps the header.")

        let padding = reader.uint32(DPXFormat.Offset.endOfLinePadding)
        let rowLength = width * bitDepth.bytesPerPixel
        let paddedLength = rowLength + (padding == DPXFormat.undefined ? 0 : Int(padding))
        rowStride = (paddedLength + DPXFormat.wordLength - 1) / DPXFormat.wordLength * DPXFormat.wordLength
        // Divides rather than multiplies: a hostile height times the stride can overflow. The last row's padding may be missing.
        let spareBytes = bytes.count - imageOffset - rowLength
        try require(spareBytes >= 0 && spareBytes / rowStride >= height - 1, "The file ends before the image does.")

        self.bitDepth = bitDepth
        transfer = reader.uint8(DPXFormat.Offset.transfer)
        colorimetric = reader.uint8(DPXFormat.Offset.colorimetric)
    }
}

/// Header fields by byte offset; the caller has checked that the header is there.
private struct DPXFieldReader {
    let bytes: UnsafeRawBufferPointer
    let isBigEndian: Bool

    func uint8(_ offset: Int) -> UInt8 { bytes[offset] }
    func uint16(_ offset: Int) -> UInt16 { bytes.integer(UInt16.self, at: offset, isBigEndian: isBigEndian) }
    func uint32(_ offset: Int) -> UInt32 { bytes.integer(UInt32.self, at: offset, isBigEndian: isBigEndian) }
}

extension UnsafeRawBufferPointer {
    /// The caller has checked that the integer lies inside the buffer.
    func integer<Value: FixedWidthInteger & BitwiseCopyable>(_ type: Value.Type, at offset: Int, isBigEndian: Bool) -> Value {
        let stored = loadUnaligned(fromByteOffset: offset, as: type)
        return isBigEndian ? Value(bigEndian: stored) : Value(littleEndian: stored)
    }
}

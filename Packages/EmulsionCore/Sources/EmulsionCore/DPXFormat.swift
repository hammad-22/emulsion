/// The DPX file format as Emulsion reads and writes it (SMPTE ST 268-1:2014; docs/CONSTANTS.md, "DPXFormat").
enum DPXFormat {
    /// "SDPX" in the file's own byte order.
    static let magic: UInt32 = 0x5344_5058
    static let genericHeaderLength = 1664
    static let industryHeaderLength = 384
    /// A 32-bit field its writer left undefined.
    static let undefined = UInt32.max
    /// Every row starts on a new 32-bit word.
    static let wordLength = 4

    /// Byte offsets of header fields. Those from `dataSign` to `endOfImagePadding` describe the first image element.
    enum Offset {
        static let magic = 0
        static let imageData = 4
        static let version = 8
        static let fileLength = 16
        static let dittoKey = 20
        static let genericHeaderLength = 24
        static let industryHeaderLength = 28
        static let userHeaderLength = 32
        static let creator = 160
        static let orientation = 768
        static let elementCount = 770
        static let width = 772
        static let height = 776
        static let dataSign = 780
        static let lowCode = 784
        static let lowQuantity = 788
        static let highCode = 792
        static let highQuantity = 796
        static let descriptor = 800
        static let transfer = 801
        static let colorimetric = 802
        static let bitDepth = 803
        static let packing = 804
        static let encoding = 806
        static let elementData = 808
        static let endOfLinePadding = 812
        static let endOfImagePadding = 816
        static let horizontalPixelAspect = 1628
        static let verticalPixelAspect = 1632
    }

    static let leftToRightTopToBottom: UInt16 = 0
    static let unsignedData: UInt32 = 0
    static let rgbDescriptor: UInt8 = 50
    static let noRunLengthEncoding: UInt16 = 0
    /// Padding at the bottom of each 32-bit word.
    static let filledMethodA: UInt16 = 1

    /// The codes shared by the transfer characteristic and colorimetric specification fields.
    enum Characteristic {
        static let printingDensity: UInt8 = 1
        static let adx: UInt8 = 13
    }

    /// Three 10-bit codes in a method A word: red in the top bits, two padding bits at the bottom.
    static func filledWord(red: UInt32, green: UInt32, blue: UInt32) -> UInt32 { red << 22 | green << 12 | blue << 2 }

    static func codes(filledWord word: UInt32) -> SIMD3<UInt16> {
        SIMD3(UInt16(word >> 22 & 1023), UInt16(word >> 12 & 1023), UInt16(word >> 2 & 1023))
    }
}

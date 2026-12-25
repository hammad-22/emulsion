import Foundation
import simd

/// A deterministic synthetic DNG Apple's RAW decoder accepts; camera value 1 = sensor white (docs).
public struct SyntheticDNG: Sendable {
    public enum Mosaic: Sendable, CaseIterable {
        /// One sample per pixel behind an RGGB colour filter array.
        case bayerRGGB
        /// Three demosaiced samples per pixel, the container ProRAW uses.
        case linearRGB

        /// TIFF/EP CFA (32803) or DNG LinearRaw (34892).
        var photometricInterpretation: UInt16 { self == .bayerRGGB ? 32803 : 34892 }
        var samplesPerPixel: Int { self == .bayerRGGB ? 1 : 3 }
        var backwardVersion: [UInt8] { self == .bayerRGGB ? [1, 1, 0, 0] : [1, 3, 0, 0] }
    }

    public let mosaic: Mosaic
    public let width: Int
    public let height: Int
    public let baselineExposureStops: Double
    /// Camera-space neutral (green = 1), DNG AsShotNeutral.
    public let asShotNeutral: SIMD3<Double>
    /// XYZ → camera, DNG ColorMatrix1 for D65.
    public let cameraFromXYZ: simd_double3x3
    public let profile: Profile?
    public let calibration: Calibration?

    /// Calibration tags beyond ColorMatrix1 (DNG 1.6, chapter 6); `nil` fields are not written.
    public struct Calibration: Sendable {
        /// How the calibration signature tags are stored; DNG allows ASCII or BYTE.
        public enum SignatureEncoding: Sendable { case ascii, byte }

        /// CalibrationIlluminant1 as an EXIF LightSource code.
        public let illuminant1: UInt16
        /// CalibrationIlluminant2 and ColorMatrix2 (XYZ → camera).
        public let illuminant2: (code: UInt16, colorMatrix: simd_double3x3)?
        public let forwardMatrix1: simd_double3x3?
        public let forwardMatrix2: simd_double3x3?
        public let cameraCalibration1: simd_double3x3?
        public let cameraCalibration2: simd_double3x3?
        public let analogBalance: SIMD3<Double>?
        public let cameraCalibrationSignature: String?
        public let profileCalibrationSignature: String?
        public let signatureEncoding: SignatureEncoding

        public init(
            illuminant1: UInt16 = SyntheticDNG.d65LightSource,
            illuminant2: (code: UInt16, colorMatrix: simd_double3x3)? = nil,
            forwardMatrix1: simd_double3x3? = nil,
            forwardMatrix2: simd_double3x3? = nil,
            cameraCalibration1: simd_double3x3? = nil,
            cameraCalibration2: simd_double3x3? = nil,
            analogBalance: SIMD3<Double>? = nil,
            cameraCalibrationSignature: String? = nil,
            profileCalibrationSignature: String? = nil,
            signatureEncoding: SignatureEncoding = .ascii
        ) {
            self.illuminant1 = illuminant1
            self.illuminant2 = illuminant2
            self.forwardMatrix1 = forwardMatrix1
            self.forwardMatrix2 = forwardMatrix2
            self.cameraCalibration1 = cameraCalibration1
            self.cameraCalibration2 = cameraCalibration2
            self.analogBalance = analogBalance
            self.cameraCalibrationSignature = cameraCalibrationSignature
            self.profileCalibrationSignature = profileCalibrationSignature
            self.signatureEncoding = signatureEncoding
        }

        var entries: [TIFFEntry] {
            func signature(_ tag: TIFFTag, _ text: String?) -> TIFFEntry? {
                text.map { signatureEncoding == .ascii ? .ascii(tag, $0) : .bytes(tag, Array($0.utf8) + [0]) }
            }
            func matrix(_ tag: TIFFTag, _ m: simd_double3x3?) -> TIFFEntry? {
                m.map { .signedRational(tag, SyntheticDNG.rowMajor($0)) }
            }
            let optional: [TIFFEntry?] = [
                .short(.calibrationIlluminant1, [illuminant1]),
                illuminant2.map { .short(.calibrationIlluminant2, [$0.code]) },
                matrix(.colorMatrix2, illuminant2?.colorMatrix),
                matrix(.forwardMatrix1, forwardMatrix1),
                matrix(.forwardMatrix2, forwardMatrix2),
                matrix(.cameraCalibration1, cameraCalibration1),
                matrix(.cameraCalibration2, cameraCalibration2),
                analogBalance.map { .rational(.analogBalance, [$0.x, $0.y, $0.z]) },
                signature(.cameraCalibrationSignature, cameraCalibrationSignature),
                signature(.profileCalibrationSignature, profileCalibrationSignature),
            ]
            return optional.compactMap(\.self)
        }
    }

    /// The DNG profile tags Apple's 48 MP ProRAW uses to brighten its image.
    public struct Profile: Sendable {
        /// ProfileGainTableMap (DNG 1.6) holding one gain everywhere.
        public let gainTableGain: Float
        /// ProfileToneCurve (input, output) pairs from (0, 0) to (1, 1), linear; identity by default.
        public let toneCurve: [SIMD2<Float>]

        public init(gainTableGain: Float, toneCurve: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 1)]) {
            self.gainTableGain = gainTableGain
            self.toneCurve = toneCurve
        }
    }

    private static let blackLevel = 0
    private static let whiteLevel = Int(UInt16.max)

    public init(
        mosaic: Mosaic, width: Int, height: Int, baselineExposureStops: Double = 0, asShotNeutral: SIMD3<Double>,
        cameraFromXYZ: simd_double3x3, profile: Profile? = nil, calibration: Calibration? = nil
    ) {
        precondition(width > 0 && height > 0 && width.isMultiple(of: 2) && height.isMultiple(of: 2), "DNG size must be even")
        self.mosaic = mosaic
        self.width = width
        self.height = height
        self.baselineExposureStops = baselineExposureStops
        self.asShotNeutral = asShotNeutral
        self.cameraFromXYZ = cameraFromXYZ
        self.profile = profile
        self.calibration = calibration
    }

    /// The file; `camera(x, y)` is the camera-space value of a pixel, y = 0 the top row.
    public func data(_ camera: (Int, Int) -> SIMD3<Double>) -> Data {
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * mosaic.samplesPerPixel * MemoryLayout<UInt16>.size)
        let span = Double(Self.whiteLevel - Self.blackLevel)
        for y in 0..<height {
            for x in 0..<width {
                let value = camera(x, y)
                let samples: [Double] =
                    switch mosaic {
                    case .bayerRGGB: [value[Self.rggbChannel(x: x, y: y)]]
                    case .linearRGB: [value.x, value.y, value.z]
                    }
                for sample in samples {
                    let code = UInt16(Double(Self.blackLevel) + (min(max(sample, 0), 1) * span).rounded())
                    pixels += code.littleEndianBytes
                }
            }
        }
        return TIFFWriter.file(entries: entries(stripByteCount: pixels.count), pixels: pixels, minimumSize: Self.minimumFileSize)
    }

    /// Measured: ImageIO reads DNGs under about 100 KiB as TIFF (macOS 27.2).
    private static let minimumFileSize = 128 * 1024

    private static func rggbChannel(x: Int, y: Int) -> Int { (x % 2) + (y % 2) }

    /// The tags CIRAWFilter needs (macOS 27.2; docs/CONSTANTS.md, "SyntheticDNG").
    private func entries(stripByteCount: Int) -> [TIFFEntry] {
        let samples = mosaic.samplesPerPixel
        var entries: [TIFFEntry] = [
            .long(.newSubFileType, [0]),
            .long(.imageWidth, [UInt32(width)]),
            .long(.imageLength, [UInt32(height)]),
            .short(.bitsPerSample, Array(repeating: 16, count: samples)),
            .short(.compression, [Self.uncompressed]),
            .short(.photometricInterpretation, [mosaic.photometricInterpretation]),
            .ascii(.make, "Emulsion"),
            .ascii(.model, "Synthetic"),
            .long(.stripOffsets, [0]),
            .short(.samplesPerPixel, [UInt16(samples)]),
            .long(.rowsPerStrip, [UInt32(height)]),
            .long(.stripByteCounts, [UInt32(stripByteCount)]),
            .bytes(.dngVersion, profile == nil ? Self.dngVersion : Self.gainTableDNGVersion),
            .bytes(.dngBackwardVersion, mosaic.backwardVersion),
            .ascii(.uniqueCameraModel, "Emulsion Synthetic"),
            .long(.blackLevel, Array(repeating: UInt32(Self.blackLevel), count: samples)),
            .long(.whiteLevel, Array(repeating: UInt32(Self.whiteLevel), count: samples)),
            .signedRational(.colorMatrix1, Self.rowMajor(cameraFromXYZ)),
            .rational(.asShotNeutral, [asShotNeutral.x, asShotNeutral.y, asShotNeutral.z]),
            .signedRational(.baselineExposure, [baselineExposureStops]),
        ]
        entries += (calibration ?? Calibration()).entries
        if mosaic == .bayerRGGB {
            entries += [
                .short(.cfaRepeatPatternDim, [2, 2]),
                .bytes(.cfaPattern, Self.rggbPattern),
            ]
        }
        if let profile {
            entries += [
                .undefined(.profileGainTableMap, Self.gainTableMap(gain: profile.gainTableGain)),
                .float(.profileToneCurve, profile.toneCurve.flatMap { [$0.x, $0.y] }),
                .long(.defaultBlackRender, [Self.defaultBlackRenderNone]),
            ]
        }
        return entries
    }

    private static let uncompressed: UInt16 = 1
    private static let dngVersion: [UInt8] = [1, 4, 0, 0]
    private static let gainTableDNGVersion: [UInt8] = [1, 6, 0, 0]
    private static let rggbPattern: [UInt8] = [0, 1, 1, 2]
    /// DefaultBlackRender 1: no automatic black subtraction, as in iPhone ProRAW.
    private static let defaultBlackRenderNone: UInt32 = 1

    /// Stream layout of DNG SDK `dng_gain_table_map::GetStream`, in the file's byte order.
    private static func gainTableMap(gain: Float) -> [UInt8] {
        let points = 2
        let tablePoints = 2
        let spacing = 1.0
        let origin = 0.0
        // Weights of R, G, B, min and max: any choice gives the same uniform gain.
        let weights: [Float] = [0.25, 0.5, 0.25, 0, 0]
        var bytes = UInt32(points).littleEndianBytes + UInt32(points).littleEndianBytes
        bytes += [spacing, spacing, origin, origin].flatMap(\.bitPattern.littleEndianBytes)
        bytes += UInt32(tablePoints).littleEndianBytes
        bytes += weights.flatMap(\.bitPattern.littleEndianBytes)
        bytes += Array(repeating: gain, count: points * points * tablePoints).flatMap(\.bitPattern.littleEndianBytes)
        return bytes
    }

    /// EXIF LightSource code for D65, the calibration illuminant of ColorMatrix1 unless a `Calibration` names another.
    public static let d65LightSource: UInt16 = 21

    /// A matrix as a DNG tag stores it, row by row.
    static func rowMajor(_ m: simd_double3x3) -> [Double] {
        (0..<3).flatMap { row in (0..<3).map { m[$0, row] } }
    }
}

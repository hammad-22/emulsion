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
    public let dualCalibration: DualCalibration?

    /// Optional second-illuminant and forward-matrix calibration tags (DNG 1.7.1.0 Chapter 6).
    public struct DualCalibration: Sendable {
        public let illuminant1Code: UInt16
        public let illuminant2Code: UInt16
        public let colorMatrix2: simd_double3x3
        public let forwardMatrix1: simd_double3x3?
        public let forwardMatrix2: simd_double3x3?
        public let cameraCalibration1: simd_double3x3?
        public let cameraCalibration2: simd_double3x3?
        public let analogBalance: SIMD3<Double>?
        public let cameraCalibrationSignature: String?
        public let profileCalibrationSignature: String?

        public init(
            illuminant1Code: UInt16 = 17,
            illuminant2Code: UInt16 = 21,
            colorMatrix2: simd_double3x3,
            forwardMatrix1: simd_double3x3? = nil,
            forwardMatrix2: simd_double3x3? = nil,
            cameraCalibration1: simd_double3x3? = nil,
            cameraCalibration2: simd_double3x3? = nil,
            analogBalance: SIMD3<Double>? = nil,
            cameraCalibrationSignature: String? = nil,
            profileCalibrationSignature: String? = nil
        ) {
            self.illuminant1Code = illuminant1Code
            self.illuminant2Code = illuminant2Code
            self.colorMatrix2 = colorMatrix2
            self.forwardMatrix1 = forwardMatrix1
            self.forwardMatrix2 = forwardMatrix2
            self.cameraCalibration1 = cameraCalibration1
            self.cameraCalibration2 = cameraCalibration2
            self.analogBalance = analogBalance
            self.cameraCalibrationSignature = cameraCalibrationSignature
            self.profileCalibrationSignature = profileCalibrationSignature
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
        cameraFromXYZ: simd_double3x3, profile: Profile? = nil, dualCalibration: DualCalibration? = nil
    ) {
        precondition(width > 0 && height > 0 && width.isMultiple(of: 2) && height.isMultiple(of: 2), "DNG size must be even")
        self.mosaic = mosaic
        self.width = width
        self.height = height
        self.baselineExposureStops = baselineExposureStops
        self.asShotNeutral = asShotNeutral
        self.cameraFromXYZ = cameraFromXYZ
        self.profile = profile
        self.dualCalibration = dualCalibration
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
            .signedRational(.colorMatrix1, (0..<3).flatMap { row in (0..<3).map { cameraFromXYZ[$0, row] } }),
            .rational(.asShotNeutral, [asShotNeutral.x, asShotNeutral.y, asShotNeutral.z]),
            .signedRational(.baselineExposure, [baselineExposureStops]),
            .short(.calibrationIlluminant1, [dualCalibration?.illuminant1Code ?? Self.d65LightSource]),
        ]
        if let dual = dualCalibration {
            func rowMajor(_ m: simd_double3x3) -> [Double] {
                (0..<3).flatMap { row in (0..<3).map { m[$0, row] } }
            }
            entries += [
                .signedRational(.colorMatrix2, rowMajor(dual.colorMatrix2)),
                .short(.calibrationIlluminant2, [dual.illuminant2Code]),
            ]
            if let fm1 = dual.forwardMatrix1 { entries.append(.signedRational(.forwardMatrix1, rowMajor(fm1))) }
            if let fm2 = dual.forwardMatrix2 { entries.append(.signedRational(.forwardMatrix2, rowMajor(fm2))) }
            if let cc1 = dual.cameraCalibration1 { entries.append(.signedRational(.cameraCalibration1, rowMajor(cc1))) }
            if let cc2 = dual.cameraCalibration2 { entries.append(.signedRational(.cameraCalibration2, rowMajor(cc2))) }
            if let ab = dual.analogBalance { entries.append(.rational(.analogBalance, [ab.x, ab.y, ab.z])) }
            if let sig = dual.cameraCalibrationSignature { entries.append(.ascii(.cameraCalibrationSignature, sig)) }
            if let sig = dual.profileCalibrationSignature { entries.append(.ascii(.profileCalibrationSignature, sig)) }
        }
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

    private static let d65LightSource: UInt16 = 21
}

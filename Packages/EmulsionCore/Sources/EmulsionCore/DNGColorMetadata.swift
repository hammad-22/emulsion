import Foundation
import ImageIO
import simd

/// Read-only Adobe DNG color calibration metadata, read through ImageIO's properties without decoding pixels (MOV-206).
///
/// For offline and diagnostic use; no render path reads it. Covers three-channel cameras and the first two calibration
/// illuminants (DNG 1.6's third illuminant and `IlluminantData` for code 255 are not read); other files give `nil` fields.
package struct DNGColorMetadata: Sendable, Equatable {
    /// TIFF/EP `PhotometricInterpretation` (tag 262) values distinguishing Bayer CFA from LinearRaw (ProRAW).
    package enum Photometric: UInt16, Sendable, Equatable {
        case cfa = 32803
        case linearRaw = 34892
    }

    /// EXIF `LightSource` codes, which `CalibrationIlluminant1/2` use, with their nominal correlated color temperatures.
    package enum CalibrationIlluminant: UInt16, Sendable, Equatable {
        case daylight = 1
        case fluorescent = 2
        case tungsten = 3
        case flash = 4
        case fineWeather = 9
        case cloudyWeather = 10
        case shade = 11
        case daylightFluorescent = 12
        case dayWhiteFluorescent = 13
        case coolWhiteFluorescent = 14
        case whiteFluorescent = 15
        case warmWhiteFluorescent = 16
        case standardLightA = 17
        case standardLightB = 18
        case standardLightC = 19
        case d55 = 20
        case d65 = 21
        case d75 = 22
        case d50 = 23
        case isoStudioTungsten = 24

        /// Kelvin for the inverse-CCT interpolation; the DNG spec leaves these to the reader. CIE illuminants and the
        /// fluorescents (as CIE F1, F8, F2, F3 and F4) use their CIE 15:2004 CCTs, which colour-science's Ohno 2013
        /// reproduces within 10 K; the weather and flash presets use the conventional photographic values.
        package var kelvin: Double {
            switch self {
            case .tungsten, .standardLightA: 2856
            case .warmWhiteFluorescent: 2940
            case .isoStudioTungsten: 3200
            case .whiteFluorescent: 3450
            case .fluorescent, .coolWhiteFluorescent: 4230
            case .standardLightB: 4874
            case .dayWhiteFluorescent: 5000
            case .d50: 5003
            case .daylight, .flash, .fineWeather: 5500
            case .d55: 5503
            case .daylightFluorescent: 6430
            case .cloudyWeather: 6500
            case .d65: 6504
            case .standardLightC: 6774
            case .shade: 7500
            case .d75: 7504
            }
        }
    }

    /// ICC / DNG PCS D50 reference white point (Y = 1).
    static let d50WhitePoint = SIMD3<Double>(0.96422, 1.0, 0.82521)

    package let photometric: Photometric?
    package let colorMatrix1: simd_double3x3?
    package let colorMatrix2: simd_double3x3?
    package let forwardMatrix1: simd_double3x3?
    package let forwardMatrix2: simd_double3x3?
    package let cameraCalibration1: simd_double3x3?
    package let cameraCalibration2: simd_double3x3?
    package let cameraCalibrationSignature: String?
    package let profileCalibrationSignature: String?
    package let calibrationIlluminant1: CalibrationIlluminant?
    package let calibrationIlluminant2: CalibrationIlluminant?
    package let analogBalance: SIMD3<Double>?
    package let asShotNeutral: SIMD3<Double>?
    package let asShotWhiteXY: SIMD2<Double>?
    package let baselineExposure: Double?

    init(
        photometric: Photometric? = nil,
        colorMatrix1: simd_double3x3? = nil,
        colorMatrix2: simd_double3x3? = nil,
        forwardMatrix1: simd_double3x3? = nil,
        forwardMatrix2: simd_double3x3? = nil,
        cameraCalibration1: simd_double3x3? = nil,
        cameraCalibration2: simd_double3x3? = nil,
        cameraCalibrationSignature: String? = nil,
        profileCalibrationSignature: String? = nil,
        calibrationIlluminant1: CalibrationIlluminant? = nil,
        calibrationIlluminant2: CalibrationIlluminant? = nil,
        analogBalance: SIMD3<Double>? = nil,
        asShotNeutral: SIMD3<Double>? = nil,
        asShotWhiteXY: SIMD2<Double>? = nil,
        baselineExposure: Double? = nil
    ) {
        self.photometric = photometric
        self.colorMatrix1 = colorMatrix1
        self.colorMatrix2 = colorMatrix2
        self.forwardMatrix1 = forwardMatrix1
        self.forwardMatrix2 = forwardMatrix2
        self.cameraCalibration1 = cameraCalibration1
        self.cameraCalibration2 = cameraCalibration2
        self.cameraCalibrationSignature = cameraCalibrationSignature
        self.profileCalibrationSignature = profileCalibrationSignature
        self.calibrationIlluminant1 = calibrationIlluminant1
        self.calibrationIlluminant2 = calibrationIlluminant2
        self.analogBalance = analogBalance
        self.asShotNeutral = asShotNeutral
        self.asShotWhiteXY = asShotWhiteXY
        self.baselineExposure = baselineExposure
    }

    /// From the first image of a file; `nil` unless ImageIO reads it as a DNG.
    package init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        self.init(properties: properties)
    }

    /// From one image's ImageIO properties; `nil` without a DNG dictionary. Values of the wrong type, count or range
    /// read as absent.
    init?(properties: [CFString: Any]) {
        guard let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any] else { return nil }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]

        self.init(
            photometric: Self.uint16(tiff?[kCGImagePropertyTIFFPhotometricInterpretation]).flatMap(Photometric.init),
            colorMatrix1: Self.matrix3x3(dng[kCGImagePropertyDNGColorMatrix1]),
            colorMatrix2: Self.matrix3x3(dng[kCGImagePropertyDNGColorMatrix2]),
            forwardMatrix1: Self.matrix3x3(dng[kCGImagePropertyDNGForwardMatrix1]),
            forwardMatrix2: Self.matrix3x3(dng[kCGImagePropertyDNGForwardMatrix2]),
            // Measured (macOS 27.2): ImageIO files tags 50723/50724 under "ColorCalibration1/2", not its own key names.
            cameraCalibration1: Self.matrix3x3(dng[kCGImagePropertyDNGCameraCalibration1])
                ?? Self.matrix3x3(dng["ColorCalibration1" as CFString]),
            cameraCalibration2: Self.matrix3x3(dng[kCGImagePropertyDNGCameraCalibration2])
                ?? Self.matrix3x3(dng["ColorCalibration2" as CFString]),
            cameraCalibrationSignature: Self.signature(dng[kCGImagePropertyDNGCameraCalibrationSignature]),
            profileCalibrationSignature: Self.signature(dng[kCGImagePropertyDNGProfileCalibrationSignature]),
            calibrationIlluminant1: Self.uint16(dng[kCGImagePropertyDNGCalibrationIlluminant1]).flatMap(CalibrationIlluminant.init),
            calibrationIlluminant2: Self.uint16(dng[kCGImagePropertyDNGCalibrationIlluminant2]).flatMap(CalibrationIlluminant.init),
            analogBalance: Self.vector3(dng[kCGImagePropertyDNGAnalogBalance]),
            asShotNeutral: Self.vector3(dng[kCGImagePropertyDNGAsShotNeutral]),
            asShotWhiteXY: Self.vector2(dng[kCGImagePropertyDNGAsShotWhiteXY]),
            baselineExposure: Self.number(dng[kCGImagePropertyDNGBaselineExposure])
        )
    }

    /// DNG Chapter 6 weight of the second calibration at correlated color temperature `kelvin`: linear in `1/T`
    /// between the two calibration illuminants, the nearest one outside them (0 selects illuminant 1, 1 illuminant 2).
    func interpolationWeight(forKelvin kelvin: Double) -> Double {
        guard kelvin > 0, kelvin.isFinite,
            let t1 = calibrationIlluminant1?.kelvin,
            let t2 = calibrationIlluminant2?.kelvin,
            t1 != t2
        else { return 0 }
        let g = (1 / kelvin - 1 / t1) / (1 / t2 - 1 / t1)
        return min(1, max(0, g))
    }

    /// DNG Chapter 6 `CameraToXYZ_D50` at correlated color temperature `kelvin`, which the caller supplies (the spec
    /// finds it from the white balance by iteration). `nil` when the calibration can't give a finite transform.
    ///
    /// With `ForwardMatrix`: `FM * D * Inverse(AB * CC)`. Otherwise: `CA * Inverse(AB * CC * CM)`, with `CA` the Bradford
    /// adaptation from the white to D50. The spec leaves the second form's scale open; it is scaled here so the camera
    /// neutral maps to D50 at Y = 1, as the first form does by definition.
    package func cameraToXYZD50(kelvin: Double, whiteBalanceNeutral: SIMD3<Double>? = nil) -> simd_double3x3? {
        let g = interpolationWeight(forKelvin: kelvin)
        let abCC = simd_double3x3(diagonal: analogBalance ?? SIMD3(1, 1, 1)) * resolvedCameraCalibration(weight: g)
        guard abs(abCC.determinant) > Self.singularDeterminant else { return nil }

        let cm = Self.interpolate(colorMatrix1, colorMatrix2, weight: g)
        guard let neutral = resolvedCameraNeutral(override: whiteBalanceNeutral, abCC: abCC, colorMatrix: cm) else {
            return nil
        }

        let transform: simd_double3x3
        if let fm = Self.interpolate(forwardMatrix1, forwardMatrix2, weight: g) {
            let referenceFromCamera = abCC.inverse
            let referenceNeutral = referenceFromCamera * neutral
            guard referenceNeutral.min() > 0 else { return nil }
            transform = fm * simd_double3x3(diagonal: 1 / referenceNeutral) * referenceFromCamera
        } else {
            guard let cm else { return nil }
            let xyzToCamera = abCC * cm
            guard abs(xyzToCamera.determinant) > Self.singularDeterminant else { return nil }
            let cameraToXYZ = xyzToCamera.inverse
            let white = cameraToXYZ * neutral
            guard white.min() > 0 else { return nil }
            transform = ColorMath.bradford(fromWhite: white, toWhite: Self.d50WhitePoint) * cameraToXYZ
        }
        return Self.isFinite(transform) ? transform : nil
    }

    /// Below this a calibration matrix is treated as singular.
    private static let singularDeterminant = 1e-12

    private static func interpolate(_ m1: simd_double3x3?, _ m2: simd_double3x3?, weight g: Double) -> simd_double3x3? {
        guard let m1 else { return m2 }
        guard let m2 else { return m1 }
        return m1 * (1 - g) + m2 * g
    }

    /// DNG Chapter 6: `CameraCalibration1/2` apply only when the camera and profile calibration signatures match
    /// (an absent signature reads as empty, so both absent match); each missing matrix is identity.
    private func resolvedCameraCalibration(weight g: Double) -> simd_double3x3 {
        guard (cameraCalibrationSignature ?? "") == (profileCalibrationSignature ?? "") else {
            return matrix_identity_double3x3
        }
        let identity = matrix_identity_double3x3
        return (cameraCalibration1 ?? identity) * (1 - g) + (cameraCalibration2 ?? identity) * g
    }

    /// The white balance's camera neutral: the override, else `AsShotNeutral`, else `AsShotWhiteXY` through
    /// `XYZtoCamera = AB * CC * CM` (Chapter 6), else unity.
    private func resolvedCameraNeutral(
        override: SIMD3<Double>?,
        abCC: simd_double3x3,
        colorMatrix: simd_double3x3?
    ) -> SIMD3<Double>? {
        if let override { return override }
        if let asShotNeutral { return asShotNeutral }
        guard let xy = asShotWhiteXY else { return SIMD3(1, 1, 1) }
        guard xy.y > 0, let colorMatrix else { return nil }
        let derived = abCC * colorMatrix * ColorMath.xyz(xy)
        return derived.min() > 0 ? derived : nil
    }

    static func isFinite(_ m: simd_double3x3) -> Bool {
        [m.columns.0, m.columns.1, m.columns.2].allSatisfy { column in (0..<3).allSatisfy { column[$0].isFinite } }
    }

    private static func number(_ raw: Any?) -> Double? {
        (raw as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite ? $0 : nil }
    }

    /// Finite numbers when `raw` is an array of exactly `count` of them.
    private static func numbers(_ raw: Any?, count: Int) -> [Double]? {
        guard let array = raw as? [NSNumber], array.count == count else { return nil }
        let values = array.map(\.doubleValue)
        return values.allSatisfy(\.isFinite) ? values : nil
    }

    private static func matrix3x3(_ raw: Any?) -> simd_double3x3? {
        guard let v = numbers(raw, count: 9) else { return nil }
        return simd_double3x3(rows: [SIMD3(v[0], v[1], v[2]), SIMD3(v[3], v[4], v[5]), SIMD3(v[6], v[7], v[8])])
    }

    private static func vector3(_ raw: Any?) -> SIMD3<Double>? {
        numbers(raw, count: 3).map { SIMD3($0[0], $0[1], $0[2]) }
    }

    private static func vector2(_ raw: Any?) -> SIMD2<Double>? {
        numbers(raw, count: 2).map { SIMD2($0[0], $0[1]) }
    }

    /// A whole number in `UInt16`'s range, so an out-of-range or fractional code isn't truncated into a real one.
    private static func uint16(_ raw: Any?) -> UInt16? {
        (raw as? NSNumber).flatMap { UInt16(exactly: $0.doubleValue) }
    }

    /// The signature tags may be ASCII or BYTE (DNG 1.6); measured (macOS 27.2): ImageIO returns BYTE as an array of
    /// numbers, read here as UTF-8 up to the terminating null. A signature that is present but unreadable reads as
    /// U+FFFD, so it can't match an absent one and let CameraCalibration through.
    private static func signature(_ raw: Any?) -> String? {
        guard let raw else { return nil }
        if let text = raw as? String { return text }
        let unreadable = "\u{FFFD}"
        guard let array = raw as? [NSNumber] else { return unreadable }
        let bytes = array.compactMap { UInt8(exactly: $0.doubleValue) }
        guard bytes.count == array.count else { return unreadable }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}

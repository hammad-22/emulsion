import Foundation
import ImageIO
import simd

/// Read-only Adobe DNG 1.7.1.0 color calibration metadata parsed from `CGImageSource` without decoding pixels (MOV-206).
package struct DNGColorMetadata: Sendable, Equatable {
    /// TIFF/EP `PhotometricInterpretation` (tag 262) values distinguishing Bayer CFA from LinearRaw (ProRAW).
    package enum Photometric: UInt16, Sendable, Equatable {
        case cfa = 32803
        case linearRaw = 34892
    }

    /// EXIF / DNG 1.7.1.0 `CalibrationIlluminant` LightSource codes and nominal correlated color temperatures (K).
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

        /// Nominal correlated color temperature in kelvin for DNG Chapter 6 inverse-CCT (`1/T`) interpolation.
        package var kelvin: Double {
            switch self {
            case .tungsten, .standardLightA: 2856
            case .warmWhiteFluorescent: 2940
            case .isoStudioTungsten: 3200
            case .whiteFluorescent: 3450
            case .fluorescent, .coolWhiteFluorescent: 4200
            case .standardLightB: 4874
            case .dayWhiteFluorescent: 5000
            case .d50: 5003
            case .daylight, .flash, .fineWeather: 5500
            case .d55: 5503
            case .daylightFluorescent: 6400
            case .cloudyWeather: 6500
            case .d65: 6504
            case .standardLightC: 6774
            case .shade: 7500
            case .d75: 7504
            }
        }
    }

    /// ICC / DNG PCS D50 reference white point (Y = 1).
    package static let d50WhitePoint = SIMD3<Double>(0.96422, 1.0, 0.82521)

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

    package init(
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

    package init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        self.init(imageSource: source)
    }

    package init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        self.init(imageSource: source)
    }

    package init?(imageSource: CGImageSource, index: Int = 0) {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any],
            let dng = properties[kCGImagePropertyDNGDictionary] as? [CFString: Any]
        else { return nil }

        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let rawPhotometric = (tiff?[kCGImagePropertyTIFFPhotometricInterpretation] as? NSNumber)?.uint16Value

        self.init(
            photometric: rawPhotometric.flatMap(Photometric.init(rawValue:)),
            colorMatrix1: Self.matrix3x3(dng[kCGImagePropertyDNGColorMatrix1]),
            colorMatrix2: Self.matrix3x3(dng[kCGImagePropertyDNGColorMatrix2]),
            forwardMatrix1: Self.matrix3x3(dng[kCGImagePropertyDNGForwardMatrix1]),
            forwardMatrix2: Self.matrix3x3(dng[kCGImagePropertyDNGForwardMatrix2]),
            // Apple's ImageIO writes DNG tags 50723/50724 under "ColorCalibration1/2" rather than kCGImagePropertyDNGCameraCalibration1/2.
            cameraCalibration1: Self.matrix3x3(dng[kCGImagePropertyDNGCameraCalibration1] ?? dng["ColorCalibration1" as CFString]),
            cameraCalibration2: Self.matrix3x3(dng[kCGImagePropertyDNGCameraCalibration2] ?? dng["ColorCalibration2" as CFString]),
            cameraCalibrationSignature: dng[kCGImagePropertyDNGCameraCalibrationSignature] as? String,
            profileCalibrationSignature: dng[kCGImagePropertyDNGProfileCalibrationSignature] as? String,
            calibrationIlluminant1: Self.illuminant(dng[kCGImagePropertyDNGCalibrationIlluminant1]),
            calibrationIlluminant2: Self.illuminant(dng[kCGImagePropertyDNGCalibrationIlluminant2]),
            analogBalance: Self.vector3(dng[kCGImagePropertyDNGAnalogBalance]),
            asShotNeutral: Self.vector3(dng[kCGImagePropertyDNGAsShotNeutral]),
            asShotWhiteXY: Self.vector2(dng[kCGImagePropertyDNGAsShotWhiteXY]),
            baselineExposure: (dng[kCGImagePropertyDNGBaselineExposure] as? NSNumber)?.doubleValue
        )
    }

    /// DNG 1.7.1.0 Chapter 6 dual-illuminant inverse-CCT (`1/T`) interpolation weight in `[0, 1]`
    /// (0 selects illuminant 1; 1 selects illuminant 2).
    package func interpolationWeight(forKelvin kelvin: Double) -> Double {
        guard kelvin > 0, kelvin.isFinite,
            let t1 = calibrationIlluminant1?.kelvin,
            let t2 = calibrationIlluminant2?.kelvin,
            t1 != t2
        else { return 0 }
        let inv1 = 1.0 / t1
        let inv2 = 1.0 / t2
        let invT = 1.0 / kelvin
        let g = (invT - inv1) / (inv2 - inv1)
        return min(1.0, max(0.0, g))
    }

    package func interpolateMatrix(_ m1: simd_double3x3?, _ m2: simd_double3x3?, kelvin: Double) -> simd_double3x3? {
        guard let m1 else { return m2 }
        guard let m2 else { return m1 }
        let g = interpolationWeight(forKelvin: kelvin)
        return m1 * (1.0 - g) + m2 * g
    }

    /// DNG 1.7.1.0 Chapter 6 `CameraToXYZ_D50` matrix at correlated color temperature `kelvin`.
    ///
    /// Uses `ForwardMatrix` (Method 2) when present, otherwise `ColorMatrix` + Bradford adaptation to D50 (Method 1).
    /// Both paths map the resolved camera neutral to `d50WhitePoint` with `Y = 1`.
    package func cameraToXYZD50(kelvin: Double, whiteBalanceNeutral: SIMD3<Double>? = nil) -> simd_double3x3? {
        let ab = simd_double3x3(diagonal: analogBalance ?? SIMD3(1, 1, 1))
        let cc = resolvedCameraCalibration(forKelvin: kelvin)
        let abCC = ab * cc
        guard abs(abCC.determinant) > 1e-12 else { return nil }

        let cm = interpolateMatrix(colorMatrix1, colorMatrix2, kelvin: kelvin)
        guard let neutral = resolvedCameraNeutral(override: whiteBalanceNeutral, abCC: abCC, colorMatrix: cm) else {
            return nil
        }

        if let fm = interpolateMatrix(forwardMatrix1, forwardMatrix2, kelvin: kelvin) {
            let referenceNeutral = abCC.inverse * neutral
            guard referenceNeutral.x > 0, referenceNeutral.y > 0, referenceNeutral.z > 0 else { return nil }
            let d = simd_double3x3(diagonal: SIMD3(1 / referenceNeutral.x, 1 / referenceNeutral.y, 1 / referenceNeutral.z))
            return fm * d * abCC.inverse
        }

        guard let cm else { return nil }
        let xyzToCamera = abCC * cm
        guard abs(xyzToCamera.determinant) > 1e-12 else { return nil }
        let cameraToXYZ = xyzToCamera.inverse
        let whiteXYZ = cameraToXYZ * neutral
        guard whiteXYZ.y > 0 else { return nil }
        let normalizedWhite = whiteXYZ / whiteXYZ.y
        return Self.bradfordAdaptation(from: normalizedWhite, to: Self.d50WhitePoint) * (cameraToXYZ * (1.0 / whiteXYZ.y))
    }

    /// DNG Chapter 6: apply `CameraCalibration1/2` only when camera and profile calibration signatures match,
    /// and default each missing calibration matrix independently to identity before interpolating.
    private func resolvedCameraCalibration(forKelvin kelvin: Double) -> simd_double3x3 {
        guard (cameraCalibrationSignature ?? "") == (profileCalibrationSignature ?? "") else {
            return matrix_identity_double3x3
        }
        let cc1 = cameraCalibration1 ?? matrix_identity_double3x3
        let cc2 = cameraCalibration2 ?? matrix_identity_double3x3
        let g = interpolationWeight(forKelvin: kelvin)
        return cc1 * (1.0 - g) + cc2 * g
    }

    private func resolvedCameraNeutral(
        override: SIMD3<Double>?,
        abCC: simd_double3x3,
        colorMatrix: simd_double3x3?
    ) -> SIMD3<Double>? {
        if let override { return override }
        if let asShotNeutral { return asShotNeutral }
        if let xy = asShotWhiteXY {
            guard xy.y > 0, let colorMatrix else { return nil }
            let whiteXYZ = ColorMath.xyz(xy)
            let derived = (abCC * colorMatrix) * whiteXYZ
            guard derived.x > 0, derived.y > 0, derived.z > 0 else { return nil }
            return derived
        }
        return SIMD3(1, 1, 1)
    }

    package static func bradfordAdaptation(from sourceWhite: SIMD3<Double>, to destWhite: SIMD3<Double>) -> simd_double3x3 {
        let m = ColorMath.bradfordConeFromXYZ
        let sourceCone = m * sourceWhite
        let destCone = m * destWhite
        let scale = simd_double3x3(diagonal: destCone / sourceCone)
        return m.inverse * scale * m
    }

    private static func matrix3x3(_ raw: Any?) -> simd_double3x3? {
        guard let numbers = raw as? [NSNumber], numbers.count == 9 else { return nil }
        let v = numbers.map(\.doubleValue)
        guard v.allSatisfy(\.isFinite) else { return nil }
        return simd_double3x3(rows: [
            SIMD3(v[0], v[1], v[2]),
            SIMD3(v[3], v[4], v[5]),
            SIMD3(v[6], v[7], v[8]),
        ])
    }

    private static func vector3(_ raw: Any?) -> SIMD3<Double>? {
        guard let numbers = raw as? [NSNumber], numbers.count == 3 else { return nil }
        let v = numbers.map(\.doubleValue)
        guard v.allSatisfy(\.isFinite) else { return nil }
        return SIMD3(v[0], v[1], v[2])
    }

    private static func vector2(_ raw: Any?) -> SIMD2<Double>? {
        guard let numbers = raw as? [NSNumber], numbers.count == 2 else { return nil }
        let v = numbers.map(\.doubleValue)
        guard v.allSatisfy(\.isFinite) else { return nil }
        return SIMD2(v[0], v[1])
    }

    private static func illuminant(_ raw: Any?) -> CalibrationIlluminant? {
        guard let code = (raw as? NSNumber)?.uint16Value else { return nil }
        return CalibrationIlluminant(rawValue: code)
    }
}

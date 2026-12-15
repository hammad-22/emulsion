import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

@Suite("DNG color calibration metadata (MOV-206)")
struct DNGColorMetadataTests {
    private static func maxMatrixDelta(_ a: simd_double3x3, _ b: simd_double3x3) -> Double {
        let diff = a - b
        return max(
            abs(diff.columns.0).max(),
            max(abs(diff.columns.1).max(), abs(diff.columns.2).max())
        )
    }

    @Test("Parses Bayer CFA and LinearRaw synthetic DNGs without decoding pixels", arguments: SyntheticDNG.Mosaic.allCases)
    func parsesSingleIlluminantDNG(mosaic: SyntheticDNG.Mosaic) throws {
        let neutral = SIMD3<Double>(0.48, 1.0, 0.62)
        let dng = SyntheticDNG(
            mosaic: mosaic,
            width: 8,
            height: 8,
            baselineExposureStops: 0.75,
            asShotNeutral: neutral,
            cameraFromXYZ: SyntheticDNG.sRGBCameraFromXYZ
        )
        let data = dng.data { _, _ in neutral * 0.5 }
        let meta = try #require(DNGColorMetadata(data: data))

        let expectedPhotometric: DNGColorMetadata.Photometric = mosaic == .bayerRGGB ? .cfa : .linearRaw
        #expect(meta.photometric == expectedPhotometric)
        #expect(meta.calibrationIlluminant1 == .d65)
        #expect(meta.calibrationIlluminant2 == nil)
        #expect(abs((meta.baselineExposure ?? .nan) - 0.75) < 1e-5)
        #expect(simd_length((meta.asShotNeutral ?? .zero) - neutral) < 1e-5)

        let cm1 = try #require(meta.colorMatrix1)
        #expect(Self.maxMatrixDelta(cm1, SyntheticDNG.sRGBCameraFromXYZ) < 1e-5)
        #expect(meta.forwardMatrix1 == nil)
    }

    @Test("Parses dual-illuminant ColorMatrix, ForwardMatrix, CameraCalibration and AnalogBalance tags")
    func parsesDualIlluminantTags() throws {
        let cm1 = SyntheticDNG.sRGBCameraFromXYZ
        let cm2 = simd_double3x3(diagonal: SIMD3(0.95, 1.0, 1.08)) * cm1
        let fm1 = simd_double3x3(rows: [
            SIMD3(0.43607, 0.38506, 0.14308),
            SIMD3(0.22250, 0.71688, 0.06062),
            SIMD3(0.01393, 0.09710, 0.71417),
        ])
        let fm2 = simd_double3x3(rows: [
            SIMD3(0.44500, 0.37800, 0.14122),
            SIMD3(0.23000, 0.71000, 0.06000),
            SIMD3(0.01500, 0.09500, 0.71521),
        ])
        let cc1 = simd_double3x3(diagonal: SIMD3(1.02, 1.0, 0.98))
        let cc2 = simd_double3x3(diagonal: SIMD3(0.99, 1.0, 1.03))
        let ab = SIMD3<Double>(1.05, 1.0, 0.96)
        let neutral = SIMD3<Double>(0.52, 1.0, 0.60)

        let dng = SyntheticDNG(
            mosaic: .bayerRGGB,
            width: 8,
            height: 8,
            asShotNeutral: neutral,
            cameraFromXYZ: cm1,
            dualCalibration: .init(
                illuminant1Code: DNGColorMetadata.CalibrationIlluminant.standardLightA.rawValue,
                illuminant2Code: DNGColorMetadata.CalibrationIlluminant.d65.rawValue,
                colorMatrix2: cm2,
                forwardMatrix1: fm1,
                forwardMatrix2: fm2,
                cameraCalibration1: cc1,
                cameraCalibration2: cc2,
                analogBalance: ab
            )
        )
        let meta = try #require(DNGColorMetadata(data: dng.data { _, _ in neutral * 0.5 }))

        #expect(meta.photometric == .cfa)
        #expect(meta.calibrationIlluminant1 == .standardLightA)
        #expect(meta.calibrationIlluminant2 == .d65)
        #expect(Self.maxMatrixDelta(try #require(meta.colorMatrix1), cm1) < 1e-5)
        #expect(Self.maxMatrixDelta(try #require(meta.colorMatrix2), cm2) < 1e-5)
        #expect(Self.maxMatrixDelta(try #require(meta.forwardMatrix1), fm1) < 1e-5)
        #expect(Self.maxMatrixDelta(try #require(meta.forwardMatrix2), fm2) < 1e-5)
        #expect(Self.maxMatrixDelta(try #require(meta.cameraCalibration1), cc1) < 1e-5)
        #expect(Self.maxMatrixDelta(try #require(meta.cameraCalibration2), cc2) < 1e-5)
        #expect(simd_length(try #require(meta.analogBalance) - ab) < 1e-5)
    }

    @Test("Non-DNG bytes return nil cleanly")
    func nonDNGReturnsNil() {
        #expect(DNGColorMetadata(data: Data("not a dng".utf8)) == nil)
    }

    @Test("Chapter 6 inverse-CCT (1/T) interpolation hits endpoints, clamps, and bisects at harmonic mean")
    func inverseCCTInterpolation() {
        let meta = DNGColorMetadata(calibrationIlluminant1: .standardLightA, calibrationIlluminant2: .d65)
        let t1 = DNGColorMetadata.CalibrationIlluminant.standardLightA.kelvin
        let t2 = DNGColorMetadata.CalibrationIlluminant.d65.kelvin

        #expect(abs(meta.interpolationWeight(forKelvin: t1) - 0.0) < 1e-12)
        #expect(abs(meta.interpolationWeight(forKelvin: t2) - 1.0) < 1e-12)
        #expect(meta.interpolationWeight(forKelvin: 1800) == 0.0)
        #expect(meta.interpolationWeight(forKelvin: 12000) == 1.0)

        let harmonicMid = 2 * t1 * t2 / (t1 + t2)
        #expect(abs(meta.interpolationWeight(forKelvin: harmonicMid) - 0.5) < 1e-12)
    }

    @Test("Chapter 6 ForwardMatrix path maps as-shot neutral to D50 and matches analytical formula")
    func forwardMatrixPathMapsNeutralToD50() throws {
        // D50-adapted sRGB ForwardMatrix: columns sum to DNGColorMetadata.d50WhitePoint.
        let fm1 = simd_double3x3(rows: [
            SIMD3(0.4360747, 0.3850649, 0.1430804),
            SIMD3(0.2225045, 0.7168786, 0.0606169),
            SIMD3(0.0139322, 0.0971045, 0.7141733),
        ])
        let fm2 = simd_double3x3(rows: [
            SIMD3(0.4500000, 0.3700000, 0.1442200),
            SIMD3(0.2300000, 0.7100000, 0.0600000),
            SIMD3(0.0150000, 0.0950000, 0.7152100),
        ])
        let cc = simd_double3x3(diagonal: SIMD3(1.02, 1.0, 0.97))
        let ab = SIMD3<Double>(1.04, 1.0, 0.95)
        let neutral = SIMD3<Double>(0.50, 1.0, 0.65)

        let meta = DNGColorMetadata(
            forwardMatrix1: fm1,
            forwardMatrix2: fm2,
            cameraCalibration1: cc,
            cameraCalibration2: cc,
            calibrationIlluminant1: .standardLightA,
            calibrationIlluminant2: .d65,
            analogBalance: ab,
            asShotNeutral: neutral
        )

        let harmonicMid = 2 * 2856.0 * 6504.0 / (2856.0 + 6504.0)
        let camToXYZD50 = try #require(meta.cameraToXYZD50(kelvin: harmonicMid))
        let mappedNeutral = camToXYZD50 * neutral
        #expect(simd_length(mappedNeutral - DNGColorMetadata.d50WhitePoint) < 1e-6)

        let fmMid = fm1 * 0.5 + fm2 * 0.5
        let abCC = simd_double3x3(diagonal: ab) * cc
        let refNeutral = abCC.inverse * neutral
        let expected = fmMid * simd_double3x3(diagonal: SIMD3(1 / refNeutral.x, 1 / refNeutral.y, 1 / refNeutral.z)) * abCC.inverse
        #expect(Self.maxMatrixDelta(camToXYZD50, expected) < 1e-12)
    }

    @Test("Chapter 6 ColorMatrix-only path maps as-shot neutral to D50 with Y = 1 regardless of ColorMatrix scale")
    func colorMatrixOnlyPathMapsNeutralToD50() throws {
        let neutral = SyntheticDNG.neutral(chromaticity: SyntheticDNG.d65Chromaticity, cameraFromXYZ: SyntheticDNG.sRGBCameraFromXYZ)
        let meta = DNGColorMetadata(
            colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ,
            calibrationIlluminant1: .d65,
            asShotNeutral: neutral
        )
        let camToXYZD50 = try #require(meta.cameraToXYZD50(kelvin: 6504))
        // Unnormalized mapped neutral must hit D50 directly with Y = 1.
        #expect(simd_length(camToXYZD50 * neutral - DNGColorMetadata.d50WhitePoint) < 1e-6)

        // Scaling ColorMatrix by 2 must not halve the normalized XYZ output.
        let scaledMeta = DNGColorMetadata(
            colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ * 2.0,
            calibrationIlluminant1: .d65,
            asShotNeutral: neutral
        )
        let scaledTransform = try #require(scaledMeta.cameraToXYZD50(kelvin: 6504))
        #expect(Self.maxMatrixDelta(camToXYZD50, scaledTransform) < 1e-12)
    }

    @Test("AsShotWhiteXY derives camera neutral when AsShotNeutral is absent")
    func honorsAsShotWhiteXY() throws {
        let xy = SyntheticDNG.d65Chromaticity
        let meta = DNGColorMetadata(
            colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ,
            calibrationIlluminant1: .d65,
            asShotWhiteXY: xy
        )
        let camToXYZD50 = try #require(meta.cameraToXYZD50(kelvin: 6504))
        let expectedNeutral = SyntheticDNG.camera(chromaticity: xy, cameraFromXYZ: SyntheticDNG.sRGBCameraFromXYZ)
        #expect(simd_length(camToXYZD50 * expectedNeutral - DNGColorMetadata.d50WhitePoint) < 1e-6)
    }

    @Test("CameraCalibration signatures guard application and missing CameraCalibration2 defaults to identity")
    func cameraCalibrationSignatureAndIdentityDefault() throws {
        let cc1 = simd_double3x3(diagonal: SIMD3(1.10, 1.0, 0.90))
        let neutral = SIMD3<Double>(0.5, 1.0, 0.6)
        let fm = simd_double3x3(rows: [
            SIMD3(0.4360747, 0.3850649, 0.1430804),
            SIMD3(0.2225045, 0.7168786, 0.0606169),
            SIMD3(0.0139322, 0.0971045, 0.7141733),
        ])

        // Only CameraCalibration1 present: at illuminant 2 (D65), calibration must default to identity, not cc1.
        let halfCal = DNGColorMetadata(
            forwardMatrix1: fm,
            forwardMatrix2: fm,
            cameraCalibration1: cc1,
            calibrationIlluminant1: .standardLightA,
            calibrationIlluminant2: .d65,
            asShotNeutral: neutral
        )
        let noCal = DNGColorMetadata(
            forwardMatrix1: fm,
            forwardMatrix2: fm,
            calibrationIlluminant1: .standardLightA,
            calibrationIlluminant2: .d65,
            asShotNeutral: neutral
        )
        #expect(
            Self.maxMatrixDelta(try #require(halfCal.cameraToXYZD50(kelvin: 6504)), try #require(noCal.cameraToXYZD50(kelvin: 6504)))
                < 1e-12)

        // Mismatched signatures must ignore CameraCalibration1 even at illuminant 1.
        let mismatched = DNGColorMetadata(
            forwardMatrix1: fm,
            cameraCalibration1: cc1,
            cameraCalibrationSignature: "com.apple.camera",
            profileCalibrationSignature: "com.other.profile",
            calibrationIlluminant1: .standardLightA,
            asShotNeutral: neutral
        )
        #expect(
            Self.maxMatrixDelta(try #require(mismatched.cameraToXYZD50(kelvin: 2856)), try #require(noCal.cameraToXYZD50(kelvin: 2856)))
                < 1e-12)
    }

    @Test("Fluorescent EXIF LightSource codes 12–16 parse with distinct nominal temperatures")
    func fluorescentIlluminantCodesParse() {
        let codes: [(UInt16, DNGColorMetadata.CalibrationIlluminant)] = [
            (12, .daylightFluorescent),
            (13, .dayWhiteFluorescent),
            (14, .coolWhiteFluorescent),
            (15, .whiteFluorescent),
            (16, .warmWhiteFluorescent),
        ]
        for (raw, expected) in codes {
            let parsed = DNGColorMetadata.CalibrationIlluminant(rawValue: raw)
            #expect(parsed == expected)
            #expect((parsed?.kelvin ?? 0) > 2500)
        }
    }
}

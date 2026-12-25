import EmulsionFixtures
import Foundation
import ImageIO
import Testing
import simd

@testable import EmulsionCore

/// Malformed and hostile DNG metadata: the reader never crashes and never returns a non-finite transform (MOV-206).
@Suite("DNG color calibration metadata: hostile input (MOV-206)")
struct DNGColorMetadataRobustnessTests {
    private static let neutral = SIMD3<Double>(0.52, 1.0, 0.60)
    private static let cameraCalibration1 = simd_double3x3(diagonal: SIMD3(1.10, 1.0, 0.90))
    private static let signature = "com.example.calibration"

    private static func dualIlluminantDNG(
        cameraSignature: String? = nil, profileSignature: String? = nil,
        signatureEncoding: SyntheticDNG.Calibration.SignatureEncoding = .ascii
    ) -> Data {
        let colorMatrix1 = SyntheticDNG.sRGBCameraFromXYZ
        let dng = SyntheticDNG(
            mosaic: .bayerRGGB,
            width: 8,
            height: 8,
            asShotNeutral: neutral,
            cameraFromXYZ: colorMatrix1,
            calibration: .init(
                illuminant1: DNGColorMetadata.CalibrationIlluminant.standardLightA.rawValue,
                illuminant2: (
                    DNGColorMetadata.CalibrationIlluminant.d65.rawValue,
                    simd_double3x3(diagonal: SIMD3(0.95, 1.0, 1.08)) * colorMatrix1
                ),
                cameraCalibration1: cameraCalibration1,
                cameraCalibrationSignature: cameraSignature,
                profileCalibrationSignature: profileSignature,
                signatureEncoding: signatureEncoding
            )
        )
        return dng.data { _, _ in neutral * 0.5 }
    }

    @Test("BYTE-typed calibration signatures (allowed by DNG 1.6, which ImageIO returns as numbers) still match")
    func byteTypedSignatureMatches() throws {
        let ascii = Self.dualIlluminantDNG(cameraSignature: Self.signature, profileSignature: Self.signature)
        let byteTyped = Self.dualIlluminantDNG(
            cameraSignature: Self.signature, profileSignature: Self.signature, signatureEncoding: .byte)

        let raw = try Self.properties(of: byteTyped) { _ in }[kCGImagePropertyDNGDictionary] as? [CFString: Any]
        // The premise: ImageIO hands a BYTE signature over as numbers, not a string.
        #expect(raw?[kCGImagePropertyDNGCameraCalibrationSignature] is [NSNumber])

        let reference = try #require(DNGColorMetadata(data: ascii))
        let meta = try #require(DNGColorMetadata(data: byteTyped))
        #expect(meta.cameraCalibrationSignature == Self.signature)
        let kelvin = DNGColorMetadata.CalibrationIlluminant.standardLightA.kelvin
        #expect(meta.cameraToXYZD50(kelvin: kelvin) == reference.cameraToXYZD50(kelvin: kelvin))
    }

    @Test("A BYTE-typed camera signature with no profile signature drops CameraCalibration, as the spec requires")
    func byteTypedSignatureWithoutProfileSignatureIgnoresCalibration() throws {
        let file = Self.dualIlluminantDNG(cameraSignature: Self.signature, signatureEncoding: .byte)
        let meta = try #require(DNGColorMetadata(data: file))
        let kelvin = DNGColorMetadata.CalibrationIlluminant.standardLightA.kelvin
        // The file still carries CameraCalibration1; only the signature rule may remove it.
        #expect(meta.cameraCalibration1 != nil)
        let ignored = DNGColorMetadata(
            colorMatrix1: meta.colorMatrix1,
            colorMatrix2: meta.colorMatrix2,
            calibrationIlluminant1: meta.calibrationIlluminant1,
            calibrationIlluminant2: meta.calibrationIlluminant2,
            asShotNeutral: meta.asShotNeutral)
        #expect(meta.cameraToXYZD50(kelvin: kelvin) == ignored.cameraToXYZD50(kelvin: kelvin))
    }

    /// The properties ImageIO reads from `file`, with `edit` applied to its DNG dictionary.
    private static func properties(of file: Data, editingDNG edit: (inout [CFString: Any]) -> Void) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        var properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        var dng = try #require(properties[kCGImagePropertyDNGDictionary] as? [CFString: Any])
        edit(&dng)
        properties[kCGImagePropertyDNGDictionary] = dng
        return properties
    }

    @Test(
        "An illuminant code that is fractional or outside UInt16 is unknown, not truncated into a real code",
        // 65557 = 0x10015 and 21.5 would both truncate to 21 (D65). Measured (macOS 27.2): ImageIO drops a LONG-typed
        // CalibrationIlluminant, so only another property source can hand these over.
        arguments: [65557, 21.5, -1])
    func inexactIlluminantCodeIsUnknown(code: Double) throws {
        let properties = try Self.properties(of: Self.dualIlluminantDNG()) { dng in
            dng[kCGImagePropertyDNGCalibrationIlluminant2] = NSNumber(value: code)
        }
        let meta = try #require(DNGColorMetadata(properties: properties))
        #expect(meta.calibrationIlluminant1 == .standardLightA)
        #expect(meta.calibrationIlluminant2 == nil)
    }

    @Test(
        "An unreadable camera signature never matches an absent profile signature",
        arguments: [[0xFF, 0xFE, 0] as [Double], [300, 0], [65.5]])
    func unreadableSignatureDropsCalibration(bytes: [Double]) throws {
        let properties = try Self.properties(of: Self.dualIlluminantDNG()) { dng in
            dng[kCGImagePropertyDNGCameraCalibrationSignature] = bytes.map { NSNumber(value: $0) }
        }
        let meta = try #require(DNGColorMetadata(properties: properties))
        #expect(meta.cameraCalibration1 != nil)
        let ignored = DNGColorMetadata(
            colorMatrix1: meta.colorMatrix1,
            colorMatrix2: meta.colorMatrix2,
            calibrationIlluminant1: meta.calibrationIlluminant1,
            calibrationIlluminant2: meta.calibrationIlluminant2,
            asShotNeutral: meta.asShotNeutral)
        let kelvin = DNGColorMetadata.CalibrationIlluminant.standardLightA.kelvin
        #expect(meta.cameraToXYZD50(kelvin: kelvin) == ignored.cameraToXYZD50(kelvin: kelvin))
    }

    @Test("A malformed value under ImageIO's CameraCalibration key falls back to its ColorCalibration key")
    func malformedCameraCalibrationKeyFallsBack() throws {
        let properties = try Self.properties(of: Self.dualIlluminantDNG()) { dng in
            dng[kCGImagePropertyDNGCameraCalibration1] = [NSNumber(value: 1)]
        }
        let meta = try #require(DNGColorMetadata(properties: properties))
        let parsed = try #require(meta.cameraCalibration1)
        #expect(simd_length(parsed.columns.0 - Self.cameraCalibration1.columns.0) < 1e-5)
    }

    /// A value of any type ImageIO's dictionaries hold, or none, with numbers that are often non-finite or extreme.
    private static func hostileValue(using random: inout SplitMix64) -> Any? {
        let extremes: [Double] = [.nan, .infinity, -.infinity, 1e308, -1e308, 1e-310, 0, -1, 65557, 21.5]
        func number() -> NSNumber {
            NSNumber(value: Bool.random(using: &random) ? extremes.randomElement(using: &random)! : .random(in: -4...4, using: &random))
        }
        switch Int.random(in: 0..<6, using: &random) {
        case 0: return nil
        case 1: return number()
        case 2: return (0..<Int.random(in: 0...12, using: &random)).map { _ in number() }
        case 3: return "com.example"
        case 4: return Data([0xFF, 0xFE, 0x00])
        default: return ["9", "x", NSNull()] as [Any]
        }
    }

    @Test("Property dictionaries of the wrong types, counts and values parse without crashing and stay finite")
    func hostilePropertyDictionariesStayFinite() throws {
        let valid = try Self.properties(of: Self.dualIlluminantDNG()) { _ in }
        let validDNG = try #require(valid[kCGImagePropertyDNGDictionary] as? [CFString: Any])
        let keys: [CFString] = [
            kCGImagePropertyDNGColorMatrix1, kCGImagePropertyDNGColorMatrix2, kCGImagePropertyDNGForwardMatrix1,
            kCGImagePropertyDNGForwardMatrix2, kCGImagePropertyDNGCameraCalibration1, kCGImagePropertyDNGCameraCalibration2,
            "ColorCalibration1" as CFString, "ColorCalibration2" as CFString, kCGImagePropertyDNGCameraCalibrationSignature,
            kCGImagePropertyDNGProfileCalibrationSignature, kCGImagePropertyDNGCalibrationIlluminant1,
            kCGImagePropertyDNGCalibrationIlluminant2, kCGImagePropertyDNGAnalogBalance, kCGImagePropertyDNGAsShotNeutral,
            kCGImagePropertyDNGAsShotWhiteXY, kCGImagePropertyDNGBaselineExposure,
        ]
        var random = SplitMix64(seed: 0x206)
        for trial in 0..<2000 {
            var dng = validDNG
            for key in keys where Bool.random(using: &random) {
                dng[key] = Self.hostileValue(using: &random)
            }
            var properties = valid
            properties[kCGImagePropertyDNGDictionary] = dng
            guard let meta = DNGColorMetadata(properties: properties) else { continue }
            for matrix in [meta.colorMatrix1, meta.colorMatrix2, meta.forwardMatrix1, meta.forwardMatrix2].compactMap(\.self) {
                #expect(DNGColorMetadata.isFinite(matrix), "trial \(trial)")
            }
            for kelvin in [-1, 0, 2856, 5000, 6504, 40000, .nan, .infinity] {
                let weight = meta.interpolationWeight(forKelvin: kelvin)
                #expect((0...1).contains(weight), "trial \(trial) at \(kelvin) K")
                if let transform = meta.cameraToXYZD50(kelvin: kelvin) {
                    #expect(DNGColorMetadata.isFinite(transform), "trial \(trial) at \(kelvin) K: \(transform)")
                }
            }
        }
    }

    private static let hostileProfiles: [(String, DNGColorMetadata)] = [
        ("overflowing ColorMatrix", DNGColorMetadata(colorMatrix1: simd_double3x3(diagonal: SIMD3(repeating: 1e300)))),
        (
            "negative as-shot neutral",
            DNGColorMetadata(colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ, asShotNeutral: SIMD3(1, -1, 0.5))
        ),
        (
            "subnormal as-shot neutral",
            DNGColorMetadata(colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ, asShotNeutral: SIMD3(repeating: 1e-310))
        ),
        (
            "neutral that puts the white off the spectral locus",
            DNGColorMetadata(colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ, asShotNeutral: SIMD3(0, 1, 0))
        ),
        (
            "overflowing ForwardMatrix",
            DNGColorMetadata(
                colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ,
                forwardMatrix1: simd_double3x3(diagonal: SIMD3(repeating: 1e308)),
                asShotNeutral: SIMD3(repeating: 1e-300))
        ),
        (
            "overflowing AnalogBalance",
            DNGColorMetadata(
                colorMatrix1: SyntheticDNG.sRGBCameraFromXYZ,
                analogBalance: SIMD3(repeating: 1e200),
                asShotNeutral: neutral)
        ),
    ]

    @Test("Hostile calibrations give nil or a finite transform, never infinities or NaN", arguments: hostileProfiles)
    func hostileCalibrationsStayFinite(name: String, meta: DNGColorMetadata) {
        for kelvin in [2856.0, 5000, 6504] {
            if let transform = meta.cameraToXYZD50(kelvin: kelvin) {
                #expect(DNGColorMetadata.isFinite(transform), "\(name) at \(kelvin) K: \(transform)")
            }
        }
    }

    @Test("Corrupted and truncated files never crash the reader or give a non-finite transform")
    func corruptedFilesStayFinite() {
        let file = [UInt8](Self.dualIlluminantDNG(cameraSignature: Self.signature, profileSignature: Self.signature))
        // Header, IFD and the tag values it points to all sit in the first kilobyte; the rest is pixels and padding.
        let metadataBytes = 1024
        var random = SplitMix64(seed: 206)
        for trial in 0..<400 {
            var bytes = file
            if trial.isMultiple(of: 4) {
                // A write cut short inside the metadata and zero-padded: ImageIO reads files this small as TIFF,
                // so cutting the file itself would never reach the DNG reader.
                let cut = Int.random(in: 0..<metadataBytes, using: &random)
                bytes.replaceSubrange(cut..<metadataBytes, with: repeatElement(0, count: metadataBytes - cut))
            } else {
                for _ in 0..<Int.random(in: 1...8, using: &random) {
                    bytes[Int.random(in: 0..<metadataBytes, using: &random)] = UInt8.random(in: 0...255, using: &random)
                }
            }
            guard let meta = DNGColorMetadata(data: Data(bytes)) else { continue }
            for kelvin in [2856.0, 6504] {
                if let transform = meta.cameraToXYZD50(kelvin: kelvin) {
                    #expect(DNGColorMetadata.isFinite(transform), "trial \(trial): \(transform)")
                }
            }
        }
    }
}

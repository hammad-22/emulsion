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

    private static func dualIlluminantDNG(cameraSignature: String? = nil, profileSignature: String? = nil) -> Data {
        let colorMatrix1 = SyntheticDNG.sRGBCameraFromXYZ
        let dng = SyntheticDNG(
            mosaic: .bayerRGGB,
            width: 8,
            height: 8,
            asShotNeutral: neutral,
            cameraFromXYZ: colorMatrix1,
            dualCalibration: .init(
                illuminant1Code: DNGColorMetadata.CalibrationIlluminant.standardLightA.rawValue,
                illuminant2Code: DNGColorMetadata.CalibrationIlluminant.d65.rawValue,
                colorMatrix2: simd_double3x3(diagonal: SIMD3(0.95, 1.0, 1.08)) * colorMatrix1,
                cameraCalibration1: cameraCalibration1,
                cameraCalibrationSignature: cameraSignature,
                profileCalibrationSignature: profileSignature
            )
        )
        return dng.data { _, _ in neutral * 0.5 }
    }

    /// Rewrites the field type of one entry in the file's only IFD (little-endian TIFF, as `TIFFWriter` writes): how
    /// another writer may store a tag.
    private static func retyping(_ file: Data, tag: UInt16, to fieldType: UInt16) throws -> Data {
        var bytes = [UInt8](file)
        func uint16(at offset: Int) -> UInt16 { UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8 }
        let ifdOffset = Int(uint16(at: 4)) | Int(uint16(at: 6)) << 16
        let entryCount = Int(uint16(at: ifdOffset))
        let entrySize = 12
        let entry = try #require(
            (0..<entryCount).map { ifdOffset + 2 + $0 * entrySize }.first { uint16(at: $0) == tag },
            "tag \(tag) is not in the IFD")
        bytes[entry + 2] = UInt8(fieldType & 0xFF)
        bytes[entry + 3] = UInt8(fieldType >> 8)
        return Data(bytes)
    }

    private static let byteFieldType: UInt16 = 1
    private static let cameraCalibrationSignatureTag: UInt16 = 50931

    private static func isFinite(_ m: simd_double3x3) -> Bool {
        [m.columns.0, m.columns.1, m.columns.2].allSatisfy { column in (0..<3).allSatisfy { column[$0].isFinite } }
    }

    @Test("A BYTE-typed CameraCalibrationSignature (allowed by DNG 1.6, which ImageIO returns as numbers) still matches")
    func byteTypedSignatureMatches() throws {
        let ascii = Self.dualIlluminantDNG(cameraSignature: Self.signature, profileSignature: Self.signature)
        let byteTyped = try Self.retyping(ascii, tag: Self.cameraCalibrationSignatureTag, to: Self.byteFieldType)

        let reference = try #require(DNGColorMetadata(data: ascii))
        let meta = try #require(DNGColorMetadata(data: byteTyped))
        #expect(meta.cameraCalibrationSignature == Self.signature)
        let kelvin = DNGColorMetadata.CalibrationIlluminant.standardLightA.kelvin
        #expect(meta.cameraToXYZD50(kelvin: kelvin) == reference.cameraToXYZD50(kelvin: kelvin))
    }

    @Test("A BYTE-typed camera signature with no profile signature drops CameraCalibration, as the spec requires")
    func byteTypedSignatureWithoutProfileSignatureIgnoresCalibration() throws {
        let file = try Self.retyping(
            Self.dualIlluminantDNG(cameraSignature: Self.signature),
            tag: Self.cameraCalibrationSignatureTag,
            to: Self.byteFieldType)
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

    /// A value of any type ImageIO's dictionaries hold, or none, with numbers that are often non-finite or extreme.
    private static func hostileValue(using random: inout SplitMix) -> Any? {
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

    private static var dngKeys: [CFString] {
        [
            kCGImagePropertyDNGColorMatrix1, kCGImagePropertyDNGColorMatrix2, kCGImagePropertyDNGForwardMatrix1,
            kCGImagePropertyDNGForwardMatrix2, kCGImagePropertyDNGCameraCalibration1, kCGImagePropertyDNGCameraCalibration2,
            "ColorCalibration1" as CFString, "ColorCalibration2" as CFString, kCGImagePropertyDNGCameraCalibrationSignature,
            kCGImagePropertyDNGProfileCalibrationSignature, kCGImagePropertyDNGCalibrationIlluminant1,
            kCGImagePropertyDNGCalibrationIlluminant2, kCGImagePropertyDNGAnalogBalance, kCGImagePropertyDNGAsShotNeutral,
            kCGImagePropertyDNGAsShotWhiteXY, kCGImagePropertyDNGBaselineExposure,
        ]
    }

    @Test("Property dictionaries of the wrong types, counts and values parse without crashing and stay finite")
    func hostilePropertyDictionariesStayFinite() throws {
        let valid = try Self.properties(of: Self.dualIlluminantDNG()) { _ in }
        let validDNG = try #require(valid[kCGImagePropertyDNGDictionary] as? [CFString: Any])
        var random = SplitMix(state: 0x206)
        for trial in 0..<2000 {
            var dng = validDNG
            for key in Self.dngKeys where Bool.random(using: &random) {
                dng[key] = Self.hostileValue(using: &random)
            }
            var properties = valid
            properties[kCGImagePropertyDNGDictionary] = dng
            guard let meta = DNGColorMetadata(properties: properties) else { continue }
            for matrix in [meta.colorMatrix1, meta.colorMatrix2, meta.forwardMatrix1, meta.forwardMatrix2].compactMap(\.self) {
                #expect(Self.isFinite(matrix), "trial \(trial)")
            }
            for kelvin in [-1, 0, 2856, 5000, 6504, 40000, .nan, .infinity] {
                let weight = meta.interpolationWeight(forKelvin: kelvin)
                #expect((0...1).contains(weight), "trial \(trial) at \(kelvin) K")
                if let transform = meta.cameraToXYZD50(kelvin: kelvin) {
                    #expect(Self.isFinite(transform), "trial \(trial) at \(kelvin) K: \(transform)")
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
                #expect(Self.isFinite(transform), "\(name) at \(kelvin) K: \(transform)")
            }
        }
    }

    @Test("Corrupted and truncated files never crash the reader or give a non-finite transform")
    func corruptedFilesStayFinite() {
        let file = [UInt8](Self.dualIlluminantDNG(cameraSignature: Self.signature, profileSignature: Self.signature))
        // Header, IFD and the tag values it points to all sit in the first kilobyte; the rest is pixels and padding.
        let metadataBytes = 1024
        var random = SplitMix(state: 206)
        for trial in 0..<400 {
            var bytes = file
            if trial.isMultiple(of: 4) {
                bytes.removeLast(Int.random(in: 1..<bytes.count, using: &random))
            } else {
                for _ in 0..<Int.random(in: 1...8, using: &random) {
                    bytes[Int.random(in: 0..<metadataBytes, using: &random)] = UInt8.random(in: 0...255, using: &random)
                }
            }
            guard let meta = DNGColorMetadata(data: Data(bytes)) else { continue }
            for kelvin in [2856.0, 6504] {
                if let transform = meta.cameraToXYZD50(kelvin: kelvin) {
                    #expect(Self.isFinite(transform), "trial \(trial): \(transform)")
                }
            }
        }
    }
}

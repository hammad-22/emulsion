import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// HEIC and JPEG files with and without an HDR gain map, written in memory from a known HDR
/// scene: a mid-gray field with one patch per `patchLevels` entry, in multiples of display white.
public enum GainMapFixtures {
    public enum Container: Sendable, CaseIterable {
        case heic, jpeg
        var type: UTType { self == .heic ? .heic : .jpeg }
    }

    /// Who builds the ISO 21496-1 gain map from the HDR scene.
    public enum ISOEncoder: Sendable, CaseIterable {
        /// `CIContext` with `.hdrImage`; the SDR base is the scene clipped at display white.
        case coreImage
        /// ImageIO's `kCGImageDestinationEncodeToISOGainmap`; Apple tone-maps the SDR base itself.
        case imageIO
    }

    /// Patch light in multiples of display white (linear), left to right.
    public static let patchLevels: [Double] = [1, 2, 4, 8]
    /// Field light: scene mid-gray.
    public static let fieldLevel = 0.18
    public static let headroomStops = 3.0
    public static let cell = 32
    public static let width = cell * patchLevels.count
    public static let height = cell
    private static let patchInset = cell / 4

    /// Center of patch `i` in the unoriented image, y from the bottom (Core Image convention).
    public static func patchCenter(_ i: Int) -> (x: Int, y: Int) { (i * cell + cell / 2, height / 2) }
    /// A field pixel away from every patch.
    public static let fieldPoint = (x: 2, y: 2)

    private static let linearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    private static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    private static let context = CIContext(options: [.workingColorSpace: linearSRGB, .workingFormat: CIFormat.RGBAf])

    /// The scene in extended linear sRGB, with `headroomStops` as its content headroom.
    public static func hdrScene() -> CIImage {
        scene { $0 }.settingContentHeadroom(Float(exp2(headroomStops)))
    }

    /// The scene clipped at display white.
    public static func sdrScene() -> CIImage { scene { min($0, 1) } }

    /// The clipped scene with no gain map.
    public static func withoutGainMap(_ container: Container) -> Data? {
        encode(sdrScene(), container, options: [:])
    }

    /// An ISO 21496-1 gain map file; `orientation` (EXIF) is honoured by the `.imageIO` encoder only.
    public static func isoGainMap(
        _ container: Container, encoder: ISOEncoder, orientation: CGImagePropertyOrientation = .up
    ) -> Data? {
        switch encoder {
        case .coreImage:
            precondition(orientation == .up, "the Core Image encoder writes no orientation")
            return encode(sdrScene(), container, options: [.hdrImage: hdrScene()])
        case .imageIO:
            let hdr = hdrScene()
            guard
                let image = context.createCGImage(
                    hdr, from: hdr.extent, format: .RGBAh, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
            else { return nil }
            let properties: [CFString: Any] = [
                kCGImageDestinationEncodeRequest: kCGImageDestinationEncodeToISOGainmap,
                kCGImagePropertyOrientation: orientation.rawValue,
            ]
            return write(image, container, properties: properties)
        }
    }

    /// A file with Apple's own (pre-ISO) gain map, after Apple's article "Applying Apple HDR effect
    /// to your photos": hdr = sdr · (1 + (headroom − 1) · map), headroom in MakerApple tags 33 and 48.
    /// The 8-bit map uses the sRGB curve: Core Image's decode matches it within 2% (measured), while
    /// the Rec. 709 curve the article names reads 13% low at 2×.
    public static func appleGainMap(_ container: Container, orientation: CGImagePropertyOrientation = .up) -> Data? {
        let sdr = sdrScene()
        guard let image = context.createCGImage(sdr, from: sdr.extent, format: .RGBA8, colorSpace: displayP3) else { return nil }
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImagePropertyMakerAppleDictionary: [
                AppleMakerTag.stopsBranch: AppleMakerTag.threeStopBranch, AppleMakerTag.stopsReduction: 0.0,
            ],
        ]
        return write(image, container, properties: properties) { destination in
            CGImageDestinationAddAuxiliaryDataInfo(destination, kCGImageAuxiliaryDataTypeHDRGainMap, appleGainMapInfo() as CFDictionary)
        }
    }

    /// MakerApple tags 33 and 48 (Apple's article): 33 ≥ 1 with 48 ≤ 0.01 gives 3 − 70 · tag 48 stops.
    private enum AppleMakerTag {
        static let stopsBranch = "33"
        static let stopsReduction = "48"
        static let threeStopBranch = 1.01
    }

    private static let appleGainMapNamespace = "http://ns.apple.com/HDRGainMap/1.0/"
    /// HDRGainMapVersion 1.0, as 16.16 fixed point.
    private static let appleGainMapVersion = 65536

    private static func appleGainMapInfo() -> [CFString: Any] {
        let headroom = exp2(headroomStops)
        let map = scene { Double(Fixtures.encode(Float((max($0, 1) - 1) / (headroom - 1)))) }
        var bytes = [UInt8](repeating: 0, count: width * height)
        context.render(map, toBitmap: &bytes, rowBytes: width, bounds: map.extent, format: .L8, colorSpace: nil)
        let metadata = CGImageMetadataCreateMutable()
        CGImageMetadataRegisterNamespaceForPrefix(metadata, appleGainMapNamespace as CFString, "HDRGainMap" as CFString, nil)
        CGImageMetadataSetValueWithPath(metadata, nil, "HDRGainMap:HDRGainMapVersion" as CFString, appleGainMapVersion as CFNumber)
        let description: [String: Any] = [
            "Width": width, "Height": height, "BytesPerRow": width, "PixelFormat": kCVPixelFormatType_OneComponent8,
        ]
        return [
            kCGImageAuxiliaryDataInfoData: Data(bytes) as CFData,
            kCGImageAuxiliaryDataInfoDataDescription: description as CFDictionary,
            kCGImageAuxiliaryDataInfoMetadata: metadata,
        ]
    }

    private static func scene(_ light: (Double) -> Double) -> CIImage {
        let inset = patchInset
        let pixels = (0..<height).flatMap { row in
            (0..<width).flatMap { x -> [Float] in
                let y = height - 1 - row
                let inPatch = (inset..<cell - inset).contains(x % cell) && (inset..<cell - inset).contains(y)
                let value = Float(light(inPatch ? patchLevels[x / cell] : fieldLevel))
                return [value, value, value, 1]
            }
        }
        return CIImage(
            bitmapData: pixels.withUnsafeBytes { Data($0) }, bytesPerRow: width * 16,
            size: CGSize(width: width, height: height), format: .RGBAf, colorSpace: linearSRGB)
    }

    private static func encode(_ image: CIImage, _ container: Container, options: [CIImageRepresentationOption: Any]) -> Data? {
        switch container {
        case .heic: context.heifRepresentation(of: image, format: .RGBA8, colorSpace: displayP3, options: options)
        case .jpeg: context.jpegRepresentation(of: image, colorSpace: displayP3, options: options)
        }
    }

    private static func write(
        _ image: CGImage, _ container: Container, properties: [CFString: Any],
        auxiliary: (CGImageDestination) -> Void = { _ in }
    ) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, container.type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        auxiliary(destination)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

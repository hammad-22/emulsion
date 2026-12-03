import CoreImage
import Foundation
import ImageIO

/// How far above display white the camera rendered each pixel of a gain-map photo: its HDR
/// rendition over its SDR rendition, in linear light. Display-referred headroom the camera chose
/// to show, so a lower bound on scene light, not scene light.
// @unchecked: CIImage is an immutable recipe, safe to share across threads (as in `Negative`).
struct GainMapHeadroom: @unchecked Sendable {
    enum Kind: Sendable { case iso, apple }

    /// A channel whose ratio reaches this share of the headroom hit the map's ceiling, so its
    /// light is only bounded from below.
    static let saturationShare = 0.98
    /// Linear light added to both renditions before dividing, so near-black pixels read 1 (~10 stops below white).
    static let darkFloorLinear = 1e-3

    let kind: Kind
    /// Per channel HDR ÷ SDR in the working space, clamped to [1, headroom], with the geometry of
    /// the SDR image `Developer` decodes (EXIF orientation applied).
    let ratio: CIImage
    /// log2 of the content headroom Apple reports for the expanded HDR rendition.
    let headroomStops: Double

    var headroom: Double { exp2(headroomStops) }

    /// Per channel 1 where the ratio is above `saturationShare` of the headroom, else 0.
    var saturated: CIImage {
        ratio.applyingFilter("CIColorThreshold", parameters: ["inputThreshold": Self.saturationShare * headroom])
    }

    /// The headroom of a HEIC or JPEG with an ISO 21496-1 or Apple gain map; nil when the photo
    /// has none (plain JPEG or HEIC, RAW, PQ or HLG HEIF) or its HDR rendition adds no headroom.
    static func read(from data: Data) throws -> GainMapHeadroom? {
        guard let kind = gainMapKind(of: data) else { return nil }
        guard let sdr = CIImage(data: data, options: Developer.displayReferredDecodeOptions),
            let hdr = CIImage(data: data, options: [.applyOrientationProperty: true, .expandToHDR: true]),
            !sdr.extent.isEmpty, hdr.extent == sdr.extent
        else { throw EmulsionError.unsupportedPhoto }
        let headroom = Double(hdr.contentHeadroom)
        guard headroom > 1 else { return nil }
        return GainMapHeadroom(kind: kind, ratio: ratio(hdr: hdr, sdr: sdr, headroom: headroom), headroomStops: log2(headroom))
    }

    private static func gainMapKind(of data: Data) -> Kind? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeISOGainMap) != nil { return .iso }
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeHDRGainMap) != nil { return .apple }
        return nil
    }

    /// CIDivideBlendMode clamps its result to 0…1 (measured), so the HDR side is divided by the
    /// headroom first, the quotient clamped to [1/headroom, 1], then scaled back up.
    private static func ratio(hdr: CIImage, sdr: CIImage, headroom: Double) -> CIImage {
        let quotient = affine(sdr, scale: 1, offset: darkFloorLinear)
            .applyingFilter(
                "CIDivideBlendMode",
                parameters: [kCIInputBackgroundImageKey: affine(hdr, scale: 1 / headroom, offset: darkFloorLinear / headroom)]
            )
            .applyingFilter(
                "CIColorClamp",
                parameters: [
                    "inputMinComponents": CIVector(x: 1 / headroom, y: 1 / headroom, z: 1 / headroom, w: 0),
                    "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
                ])
        return affine(quotient, scale: headroom, offset: 0)
    }

    /// `scale · rgb + offset` per channel; alpha unchanged.
    private static func affine(_ image: CIImage, scale: Double, offset: Double) -> CIImage {
        image.applyingFilter(
            "CIColorMatrix",
            parameters: [
                "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0), "inputBiasVector": CIVector(x: offset, y: offset, z: offset, w: 0),
            ])
    }
}

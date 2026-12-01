import CoreImage
import Foundation
import Vision

/// Global registration of a dark frame to the main frame with Vision (MOV-158). The frames differ by many stops, so
/// both are first rendered alike: the dark frame scaled up to the main frame's exposure, both clipped at the main
/// frame's clip and put through a display curve, so the dark frame looks like the main one.
extension HighlightMeasurer {
    /// Display-like power for the registration renditions, so night ground and lit areas both carry texture (artistic).
    static let registrationGamma = 2.2

    /// The translation (pixels, x right, y up) that moves `dark` (fitted to the main frame's extent) onto `main`, with
    /// `gain` bringing it to the main frame's exposure; nil when Vision finds none.
    func registrationShift(of dark: CIImage, gain: Double, to main: CIImage, clipLevel: Double) throws -> CGVector? {
        guard let reference = Self.rendition(main, gain: 1, clipLevel: clipLevel),
            let floating = Self.rendition(dark, gain: gain, clipLevel: clipLevel)
        else { return nil }
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: floating, options: [:])
        try VNImageRequestHandler(cgImage: reference, options: [:]).perform([request])
        guard let transform = request.results?.first?.alignmentTransform, transform.tx.isFinite, transform.ty.isFinite else {
            return nil
        }
        let shift = CGVector(dx: transform.tx, dy: transform.ty)
        let shifted = Self.overlap(main, Self.translated(dark, by: shift), gain: gain, clipLevel: clipLevel)
        let unshifted = Self.overlap(main, dark, gain: gain, clipLevel: clipLevel)
        return shifted >= unshifted ? shift : nil
    }

    /// The mean product of the two frames' light as shares of the main frame's clip, each capped at 1: largest where
    /// their bright light lines up (Cauchy–Schwarz, for frames alike up to a shift). A frame whose rendition is mostly
    /// read noise × its gain (a night scene's darkest frame, where only small lamps clear the noise) can lead Vision
    /// astray (adjacentLamps: 204 px for none); a shift that lines the light up worse than none is refused.
    static func overlap(_ main: CIImage, _ dark: CIImage, gain: Double, clipLevel: Double) -> Double {
        func share(_ image: CIImage, _ scale: Double) -> CIImage {
            image.applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
                ]
            )
            .applyingFilter(
                "CIColorClamp",
                parameters: [
                    "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1),
                ])
        }
        let product = share(dark, gain / clipLevel).applyingFilter(
            "CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: share(main, 1 / clipLevel)])
        let mean = product.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: main.extent)])
        var pixel = [Float](repeating: 0, count: 4)
        Kernels.measurementContext.render(
            mean, toBitmap: &pixel, rowBytes: 4 * MemoryLayout<Float>.size, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBAf, colorSpace: nil)
        return Double(pixel[0]) + Double(pixel[1]) + Double(pixel[2])
    }

    /// `image` × `gain`, clipped at `clipLevel`, as 8-bit min(x ÷ clip, 1)^(1/`registrationGamma`).
    static func rendition(_ image: CIImage, gain: Double, clipLevel: Double) -> CGImage? {
        let scale = gain / clipLevel
        let display =
            image
            .applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
                ]
            )
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 1)])
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / registrationGamma])
        return Kernels.measurementContext.createCGImage(
            display, from: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB))
    }
}

import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import simd

extension Developer {
    /// A camera viewfinder frame (display-linear, working space) → an approximate preview of the
    /// scene estimate `sceneFromDisplay` makes, tagged `.previewEstimate` so it is printed
    /// absolutely, like the RAW capture it previews. Captures always develop from RAW.
    ///
    /// `sceneFromDisplay` bisects every pixel, which the live preview must not do (AGENTS.md).
    /// Its estimate is one per-channel curve in linear P3 (soft ends, then the inverse neutral
    /// print) followed by the inverse layer sensitivity, so this applies the curve, sampled once
    /// from the Swift mirror, with the built-in `CIColorCurves`, and the matrix with
    /// `CIColorMatrix`. No per-pixel iteration.
    public func viewfinderNegative(from image: CIImage) -> Negative {
        Negative(
            image: Self.viewfinderEstimate.apply(to: image), contract: .previewEstimate, clipLevel: FilmLook.displayWhiteScene,
            photoLongEdge: Self.captureLongEdge)
    }

    /// A 12 MP capture's long edge: the frame shows the grain of the photo it previews. A 48 MP one
    /// shows nearly the same grain at a frame's size (σ within 5% at 1280 px, `PreviewGrainTests`).
    static let captureLongEdge: CGFloat = 4032

    /// Sampled once per process from the default stock, whatever stock an edit prints with (docs/ENGINE.md).
    private static let viewfinderEstimate = ViewfinderEstimate(model: FilmLook.stock)
}

/// The approximate preview inverse behind `Developer.viewfinderNegative(from:)`.
///
/// `CIColorCurves` looks the table up in extended Display P3, whose sRGB-shaped encoding spaces
/// the steps by lightness instead of linear light, so the deep shadows (the floor is −6 stops)
/// aren't coarse. Table values are encoded the same way (`ColorMath.encodeSRGB`) and the filter decodes them back; it
/// doesn't clamp them, so white keeps its +4-stop estimate. Its input is clamped to the table's
/// domain, 0…1, as the kernel clamps display values, and alpha passes through
/// (`ViewfinderEstimateTests`).
struct ViewfinderEstimate {
    /// Table steps across encoded display 0…1. Measured on the gray ramp, the estimate is within
    /// 0.005 stops of the exact one at 1024 steps, for a 12 KB table. Coarser tables did worse with
    /// the earlier default stock (0.03 stops at 256, 0.08 at 128).
    static let steps = 1024
    private let table: Data
    /// P3 → working · sensitivity⁻¹ · working → P3, as `CIColorMatrix` rows: the curve's
    /// per-layer exposures become the scene estimate in the working space.
    private let rows: [CIVector]

    private static let filterSpace = CGColorSpace(name: CGColorSpace.extendedDisplayP3)!

    init(model: FilmModel) {
        let ends = model.softEnds
        let display = InputColorSpace.displayP3
        let exposures = (0..<Self.steps).map {
            model.layerExposure(fromDisplay: display.decode(signal: Double($0) / Double(Self.steps - 1)), ends: ends)
        }
        table = exposures.map { Float(ColorMath.encodeSRGB($0)) }.flatMap { [$0, $0, $0] }.withUnsafeBytes { Data($0) }
        let toWorking = InputColorSpace.displayP3.toWorking
        let m = toWorking * model.inverseSensitivity * toWorking.inverse
        rows = CIVector.rows(of: m)
    }

    func apply(to image: CIImage) -> CIImage {
        let curves = CIFilter.colorCurves()
        curves.inputImage = image
        curves.curvesData = table
        curves.curvesDomain = CIVector(x: 0, y: 1)
        curves.colorSpace = Self.filterSpace
        let matrix = CIFilter.colorMatrix()
        matrix.inputImage = curves.outputImage
        matrix.rVector = rows[0]
        matrix.gVector = rows[1]
        matrix.bVector = rows[2]
        matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        matrix.biasVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        return (matrix.outputImage ?? image).cropped(to: image.extent)
    }
}

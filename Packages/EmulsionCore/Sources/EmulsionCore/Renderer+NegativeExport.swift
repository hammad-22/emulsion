import CoreImage
import Foundation

/// The film process split where a lab splits it (MOV-183; docs/ENGINE.md, "Negative and print apart"): the negative as
/// a Cineon log DPX, and everything pointwise after it as a LUT.
extension Renderer {
    /// Points per axis of `printLUT`.
    static let printLUTSize = 65
    /// Rows of the negative rendered at a time, so a 48 MP export never holds a float copy of the whole photo.
    private static let exportRows = 512

    /// The simulated negative of `negative` under `adjustments` as a 10-bit DPX file: printing density above minimum
    /// density in Cineon log, with exposure, rating, Color, halation and light leak in it. Throws
    /// `EmulsionError.noNegativeToExport` for a display-referred source or a non-film process.
    public func negativeDPX(_ negative: Negative, _ adjustments: Adjustments) throws -> Data {
        let image = try cineonNegative(negative, adjustments)
        defer { context.clearCaches() }
        let extent = image.extent
        var file = DPXFile(width: Int(extent.width), height: Int(extent.height))
        for top in stride(from: extent.maxY, to: extent.minY, by: -CGFloat(Self.exportRows)) {
            let bottom = max(extent.minY, top - CGFloat(Self.exportRows))
            let rows = CGRect(x: extent.minX, y: bottom, width: extent.width, height: top - bottom)
            file.append(try context.floats(of: image, in: rows, colorSpace: Self.workingSpace))
        }
        return file.data
    }

    /// The print of `adjustments` as a `.cube` file, from the codes of `negativeDPX` (code / 1023) to Display P3: the
    /// printer lights, the print and scan toning. Highlights, Shadows and Grain aren't in it: they aren't functions of
    /// one pixel's density.
    public func printLUT(_ adjustments: Adjustments) throws -> Data {
        let a = adjustments.clamped()
        guard a.process == .film else { throw EmulsionError.noNegativeToExport }
        let inputs = CubeLUT.inputs(size: Self.printLUTSize)
        var image = try kernels.run(kernels.cineonToPrint, inputs.extent, [inputs] + a.filmArguments + a.model.cineonToPrintArguments)
        if a.scanToning > 0 { image = try kernels.scanToned(image, amount: a.scanToning) }
        defer { context.clearCaches() }
        let lut = CubeLUT(
            title: "Emulsion print",
            comments: [
                "Input: Emulsion negative DPX, Cineon printing density, full range (code / 1023).",
                "Output: Display P3 (D65, sRGB curve), full range.",
                "Not included: Highlights, Shadows, Grain.",
            ],
            size: Self.printLUTSize, values: try context.floats(of: image, in: image.extent, colorSpace: Self.outputSpace))
        return Data(lut.text.utf8)
    }

    /// The negative's printing density as Cineon signal (code / 1023) in the working space, over the photo's extent.
    func cineonNegative(_ negative: Negative, _ adjustments: Adjustments) throws -> CIImage {
        let a = adjustments.clamped()
        switch negative.contract {
        case .sceneReferred, .nominalScene: break
        case .displayReferred, .previewEstimate: throw EmulsionError.noNegativeToExport
        }
        guard a.process == .film else { throw EmulsionError.noNegativeToExport }
        let (scene, glow) = try exposedFilm(negative, a)
        // Without a glow, halation is 0 and so is the kernel's share of it.
        let halation = Halation.kernelArguments(
            for: a.model, amount: a.halation, backing: a.backing, maxReturn: maxReturn(for: negative, a))
        return try kernels.run(
            kernels.negativeToCineon, scene.extent,
            [scene, glow ?? CIImage(color: .clear)] + a.filmArguments + halation + [CineonLog.kernelArgument]
        ).cropped(to: negative.image.extent)
    }
}

extension CIContext {
    /// `image`'s pixels in `rect`, top row first.
    fileprivate func floats(of image: CIImage, in rect: CGRect, colorSpace: CGColorSpace) throws -> [SIMD4<Float>] {
        let (width, height) = (Int(rect.width), Int(rect.height))
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { throw EmulsionError.renderFailed }
            let destination = CIRenderDestination(
                bitmapData: base, width: width, height: height, bytesPerRow: width * MemoryLayout<SIMD4<Float>>.stride, format: .RGBAf)
            destination.colorSpace = colorSpace
            // A render task reports a failed render, which `render(_:toBitmap:…)` doesn't.
            try startTask(toRender: image, from: rect, to: destination, at: .zero).waitUntilCompleted()
        }
        return pixels
    }
}

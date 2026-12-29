import CoreImage
import Foundation

/// The film process split where a lab splits it (MOV-183; docs/ENGINE.md, "Negative and print apart"): the negative as
/// a Cineon log DPX, and everything pointwise after it as a LUT.
extension Renderer {
    /// Points per axis of `printLUT`.
    static let printLUTSize = 65
    /// Rows of the negative rendered at a time (docs/CONSTANTS.md, "Renderer").
    private static let exportRows = 2048

    /// The simulated negative of `negative` under `adjustments` as a 10-bit DPX file: printing density above minimum
    /// density in Cineon log, with exposure, rating, Color, the color mixer, halation, light leak and the photo's framing in it. Throws
    /// `EmulsionError.noNegativeToExport` for a display-referred source, a non-film process, slide film or black-and-white film.
    public func negativeDPX(_ negative: Negative, _ adjustments: Adjustments) throws -> Data {
        let image = Self.framed(try cineonNegative(negative, adjustments), adjustments.clamped().framing)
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
        guard a.process == .film, a.model.exportsNegative, let cineonToPrint = try kernels.printing(on: a.model).cineonToPrint else {
            throw EmulsionError.noNegativeToExport
        }
        let inputs = CubeLUT.inputs(size: Self.printLUTSize)
        var image = try kernels.run(
            cineonToPrint, inputs.extent, [inputs] + a.filmArguments(on: a.model) + a.model.cineonToPrintArguments)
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
        guard a.process == .film, a.model.exportsNegative else { throw EmulsionError.noNegativeToExport }
        let (exposure, glow) = try exposedFilm(negative, a, model: a.model)
        // Without a glow, halation is 0 and so is the kernel's share of it.
        let halation = Halation.kernelArguments(
            for: a.model, amount: a.halation, backing: a.backing, maxReturn: maxReturn(for: negative, a))
        return try kernels.run(
            kernels.negativeToCineon, exposure.light.extent,
            [exposure.light, glow ?? CIImage(color: .clear)] + a.filmArguments(on: a.model) + halation
                + [CineonLog.kernelArgument]
        ).cropped(to: negative.image.extent)
    }
}

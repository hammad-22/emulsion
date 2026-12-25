import CoreImage
import Foundation

extension Kernels {
    /// `halationGlowGrid` scaled up over `scene`.
    func halationGlow(
        of scene: CIImage, model: FilmModel, saturation: Double,
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)? = nil, measured: MeasuredHighlights? = nil,
        pitch: Double = Halation.workingPitchMillimetres, tuning: HalationTuning = .approved
    ) throws -> CIImage {
        try halationGlowGrid(
            of: scene, model: model, saturation: saturation, estimate: estimate, measured: measured, pitch: pitch, tuning: tuning
        ).overImage
    }

    /// The halation glow over `scene` (with a `measured` highlight energy map, the true light `trueLight(_:)` gives): its
    /// layer exposure, else boosted by the clipped-highlight `estimate`, convolved with the profile
    /// (`Halation.kernelWeights`) on a grid of `pitch` mm on the film (the image's own pixels when they are coarser) (docs/FILM-THEORY.md §6.1, docs/ENGINE.md "Halation"). With a map, the estimate only raises the
    /// map's lower bounds. `tuning`: the lab build's (`Halation+Tuning`).
    func halationGlowGrid(
        of scene: CIImage, model: FilmModel, saturation: Double,
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)? = nil, measured: MeasuredHighlights? = nil,
        pitch: Double = Halation.workingPitchMillimetres, tuning: HalationTuning = .approved
    ) throws -> HalationGlow {
        guard tuning == .approved else {
            return try tunedHalationGlowGrid(
                of: scene, model: model, saturation: saturation, estimate: estimate, measured: measured, pitch: pitch,
                tuning: tuning)
        }
        let source = try glowSource(
            of: scene, model: model, saturation: saturation, estimate: estimate, measured: measured, lit: Halation.litArgument)
        let extent = scene.extent
        return try convolvedOnFilm(
            source, pixelPitch: Halation.millimetresPerPixel(longEdge: max(extent.width, extent.height)), workingPitch: pitch,
            weights: Halation.kernelWeights(pitchMillimetres:))
    }

    /// The glow's source over `scene`'s extent: with a `measured` map, `measuredHalationSource`; else its layer exposure,
    /// boosted by the clipped-highlight `estimate` (`halationSourceClipped`, with `lit`) when given.
    func glowSource(
        of scene: CIImage, model: FilmModel, saturation: Double,
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)?, measured: MeasuredHighlights?, lit: SIMD4<Double>
    ) throws -> CIImage {
        let exposure = CIVector.rows(of: model.sensitivity) + [saturation]
        if let measured {
            return try measuredHalationSource(of: scene, measured, exposure: exposure, estimate: estimate, lit: lit)
        }
        guard let estimate else { return try run(halationSource, scene.extent, [scene] + exposure) }
        return try estimatedHalationSource(of: scene, estimate, exposure: exposure, lit: lit)
    }

    /// `source` (pixels of `pixelPitch` mm on the film) convolved with `weights` (of the grid's pitch) on a grid of
    /// `workingPitch` mm, or its own pixels when they are coarser.
    func convolvedOnFilm(
        _ source: CIImage, pixelPitch: Double, workingPitch: Double, weights: (Double) -> Halation.KernelWeights
    ) throws -> HalationGlow {
        let factor = max(1, workingPitch / pixelPitch)
        let grid = factor > 1 ? try tentAveraged(source, factor: factor) : source
        return HalationGlow(cells: try convolved(grid, weights(pixelPitch * factor)), factor: factor, extent: source.extent)
    }

    /// Clipped light resized to fill `extent`, keeping its energy: smaller by a tent-weighted average (positive weights,
    /// so a small lamp's light never rings below 0), larger by Lanczos.
    func fitted(_ light: CIImage, to extent: CGRect) throws -> CIImage {
        let scale = max(extent.width, extent.height) / max(light.extent.width, light.extent.height)
        guard scale < 1 else { return (scale == 1 ? light : light.lanczosScaled(by: scale)).cropped(to: extent) }
        let fitted = try tentAveraged(light, factor: Double(1 / scale))
        return fitted.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY)).cropped(to: extent)
    }

    /// `image` resampled to a grid at the origin with one cell per `factor` × `factor` of its pixels, each cell a
    /// tent-weighted (bilinear) average around its centre (kernel `halationTentAverage`, x then y): unlike a box it
    /// keeps a small source's centroid, so its glow doesn't jump with its sub-cell position.
    func tentAveraged(_ image: CIImage, factor: Double) throws -> CIImage {
        let e = image.extent
        let f = CGFloat(factor)
        let (columns, rows) = ((e.width / f).rounded(.up), (e.height / f).rounded(.up))
        func pass(_ input: CIImage, frame: CGRect, output: CGRect, alongX: Bool) throws -> CIImage {
            guard
                let result = halationTentAverage.apply(
                    extent: output,
                    roiCallback: { _, rect in
                        let source =
                            alongX
                            ? CGRect(
                                x: frame.minX + (rect.minX - 1) * f, y: frame.minY + rect.minY, width: (rect.width + 2) * f,
                                height: rect.height)
                            : CGRect(
                                x: frame.minX + rect.minX, y: frame.minY + (rect.minY - 1) * f, width: rect.width,
                                height: (rect.height + 2) * f)
                        return source.insetBy(dx: -1, dy: -1).integral.intersection(frame)
                    },
                    arguments: [input, CIVector(cgRect: frame), factor, alongX ? CIVector(x: 1, y: 0) : CIVector(x: 0, y: 1)])
            else { throw EmulsionError.renderFailed }
            return result
        }
        let columnsDone = try pass(image, frame: e, output: CGRect(x: 0, y: 0, width: columns, height: e.height), alongX: true)
        return try pass(columnsDone, frame: columnsDone.extent, output: CGRect(x: 0, y: 0, width: columns, height: rows), alongX: false)
    }

    /// `grid` convolved with `weights` (kernel `halationConvolution`), reflected at its edges, over its extent.
    func convolved(_ grid: CIImage, _ weights: Halation.KernelWeights) throws -> CIImage {
        let taps = weights.taps
        let mirrored = try mirroredToInfinity(grid, about: grid.extent)
        let reach = CGFloat(weights.radius)
        guard
            let glow = halationConvolution.apply(
                extent: grid.extent,
                roiCallback: { index, rect in index == 0 ? rect.insetBy(dx: -reach, dy: -reach) : taps.extent },
                arguments: [mirrored, taps, Float(weights.radius)])
        else { throw EmulsionError.renderFailed }
        return glow
    }

    /// The clipped light of `scene`, as an intermediate so no later downscale runs before its clip test (ENGINE.md).
    func clippedLight(of scene: CIImage, clipLevel: Double) throws -> CIImage {
        try run(
            highlightClippedLight, scene.extent,
            [scene, CIVector(Halation.clippedRange(clipLevel: clipLevel)), CIVector(Halation.softClipArgument)]
        )
        .insertingIntermediate(cache: true)
    }

    /// The clipped highlights of `scene`: `light` if given, else its own; `keep` may render the tiny parts into buffers.
    func clippedHighlights(
        of scene: CIImage, clipLevel: Double, light: CIImage? = nil, keep: (CIImage) throws -> CIImage = { $0 }
    ) throws -> ClippedHighlights {
        let clipped = try keep(light ?? clippedLight(of: scene, clipLevel: clipLevel))
        return ClippedHighlights(
            light: clipped, surround: try surround(of: clipped, scene: scene, clipLevel: clipLevel, keep: keep))
    }

    /// The surround over `scene`'s extent, blurred at reduced scale: r = the clipped share (from the clipped light, the
    /// full-size one in a preview), g = how lit the rest is.
    private func surround(
        of light: CIImage, scene: CIImage, clipLevel: Double, keep: (CIImage) throws -> CIImage
    ) throws -> CIImage {
        let extent = scene.extent
        let sigma =
            Halation.highlightEnergySurroundSigmaMillimetres / Halation.millimetresPerPixel(longEdge: max(extent.width, extent.height))
        let share = try run(highlightSurroundSource, extent, [light, scene, CIVector(Halation.clippedRange(clipLevel: clipLevel))])
        let level = Halation.halvings(sigma: sigma, minPixels: Kernels.exactBlurPixels, maxHalvings: Halation.surroundMaxHalvings)
        let mirrored = try mirroredHalvings(share, halvings: level)
        let n = pow(2, CGFloat(level))
        let reduced = extent.applying(CGAffineTransform(scaleX: 1 / n, y: 1 / n)).insetBy(dx: -1, dy: -1).integral
        let blurred = try keep(gaussianBlur(mirrored, sigma: Halation.reducedSigma(sigma, halvings: level)).cropped(to: reduced))
        return blurred.transformed(by: CGAffineTransform(scaleX: n, y: n)).cropped(to: extent)
    }

    /// `image` reflected at its edges, repeating without end, then halved `halvings` times. With halvings and an even
    /// origin the image is mirrored after the first halving, so no full-resolution mirror is kept: an odd
    /// width or height is first extended by its edge pixel (what the reflection puts there) to an even one, and the
    /// halved image is reflected about the original edge, half a pixel inside its last pixel's centre, which is exactly
    /// the halving of the reflected image.
    private func mirroredHalvings(_ image: CIImage, halvings: Int) throws -> CIImage {
        let e = image.extent
        let evenOrigin = [e.minX, e.minY].allSatisfy { $0.truncatingRemainder(dividingBy: 2) == 0 }
        var reduced: CIImage
        var done = 0
        if halvings > 0 && evenOrigin {
            let padded = CGRect(x: e.minX, y: e.minY, width: (e.width / 2).rounded(.up) * 2, height: (e.height / 2).rounded(.up) * 2)
            let halved = image.clampedToExtent().cropped(to: padded).halved()
            reduced = try mirroredToInfinity(halved, about: e.applying(CGAffineTransform(scaleX: 0.5, y: 0.5)))
            done = 1
        } else {
            reduced = try mirroredToInfinity(image, about: e)
        }
        for _ in done..<max(halvings, done) { reduced = reduced.halved() }
        return reduced
    }

    /// `image` reflected at the edges of `mirror` (inside its extent; pixel centres or half-way
    /// between them), repeating without end (the warp `mirroredEdges`). Unlike clamping, a bright
    /// border pixel is not repeated to infinity (review F-12), and a uniform field stays uniform up
    /// to the border.
    private func mirroredToInfinity(_ image: CIImage, about mirror: CGRect) throws -> CIImage {
        let pixels = image.extent
        guard
            let mirrored = mirroredEdges.apply(
                extent: .infinite,
                roiCallback: { _, rect in Halation.mirroredSource(of: rect, in: mirror).intersection(pixels) },
                image: image.clampedToExtent().samplingNearest(), arguments: [CIVector(cgRect: mirror)])
        else { throw EmulsionError.renderFailed }
        // An intermediate, so a later scale is not folded into the warp's nearest sampling.
        return mirrored.insertingIntermediate(cache: true)
    }
}

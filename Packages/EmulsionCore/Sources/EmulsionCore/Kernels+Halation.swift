import CoreImage
import Foundation

extension Kernels {
    /// The halation glow over `scene`: its layer exposure, boosted by the clipped-highlight `estimate`, blurred by the
    /// profile; unclamped, because one of the profile's weights is negative (docs/FILM-THEORY.md §6.1).
    func halationGlow(
        of scene: CIImage, model: FilmModel, saturation: Double,
        estimate: (energy: SIMD4<Double>, highlights: ClippedHighlights)? = nil
    ) throws -> CIImage {
        let extent = scene.extent
        let pixelsPerBase = Halation.pixelsPerBaseThickness(longEdge: max(extent.width, extent.height))
        let exposure = CIVector.rows(of: model.sensitivity) + [saturation]
        let source: CIImage
        if let estimate {
            source = try run(
                halationSourceClipped, extent,
                [scene, estimate.highlights.light, estimate.highlights.surround, estimate.highlights.frameKey] + exposure
                    + [CIVector(estimate.energy)])
        } else {
            source = try run(halationSource, extent, [scene] + exposure)
        }
        let sigmas = (0..<3).map { Halation.sigmasInBaseThicknesses[$0] * model.halationSpread * pixelsPerBase }
        let levels = Halation.levels(sigmas: sigmas)
        let pyramid = try mirroredPyramid(source, levels: levels)
        let blurs = try zip(sigmas, levels).map { sigma, level in
            try gaussianBlur(pyramid[level], sigma: Halation.reducedSigma(sigma, halvings: level))
        }
        let weights = CIVector(Halation.weights, w: 0)
        if let level = levels.first, levels.allSatisfy({ $0 == level }) {
            // One scale: mix the blurs there, then return to full size once.
            let n = pow(2, CGFloat(level))
            let reduced = extent.applying(CGAffineTransform(scaleX: 1 / n, y: 1 / n)).insetBy(dx: -1, dy: -1).integral
            return try run(halationMix, reduced, blurs + [weights]).transformed(by: CGAffineTransform(scaleX: n, y: n)).cropped(to: extent)
        }
        let returned = zip(blurs, levels).map { blur, level in
            blur.transformed(by: CGAffineTransform(scaleX: pow(2, CGFloat(level)), y: pow(2, CGFloat(level)))).cropped(to: extent)
        }
        return try run(halationMix, extent, returned + [weights])
    }

    /// The clipped light of `scene`, as an intermediate so no later downscale runs before its clip test (ENGINE.md).
    func clippedLight(of scene: CIImage, clipLevel: Double) throws -> CIImage {
        try run(highlightClippedLight, scene.extent, [scene, CIVector(Halation.clippedRange(clipLevel: clipLevel))])
            .insertingIntermediate(cache: false)
    }

    /// The clipped highlights of `scene`: `light` if given, else its own; `keep` may render the tiny parts into buffers.
    func clippedHighlights(
        of scene: CIImage, clipLevel: Double, light: CIImage? = nil, keep: (CIImage) throws -> CIImage = { $0 }
    ) throws -> ClippedHighlights {
        let (surround, frameKey) = try surroundBrightness(of: scene, clipLevel: clipLevel, keep: keep)
        return ClippedHighlights(
            light: try keep(light ?? clippedLight(of: scene, clipLevel: clipLevel)), surround: surround, frameKey: frameKey)
    }

    /// The surround brightness of `scene`, blurred at reduced scale, and the frame's mean of it (an area average there).
    private func surroundBrightness(
        of scene: CIImage, clipLevel: Double, keep: (CIImage) throws -> CIImage
    ) throws -> (surround: CIImage, frameKey: CIImage) {
        let extent = scene.extent
        let sigma = Halation.highlightEnergySurroundSigma * Halation.pixelsPerBaseThickness(longEdge: max(extent.width, extent.height))
        let brightness = try run(highlightSurroundSource, extent, [scene, CIVector(Halation.clippedRange(clipLevel: clipLevel))])
        let level = Halation.halvings(sigma: sigma, minPixels: Halation.exactBlurPixels, maxHalvings: Halation.surroundMaxHalvings)
        let pyramid = try mirroredPyramid(brightness, levels: [level])
        let n = pow(2, CGFloat(level))
        let reduced = extent.applying(CGAffineTransform(scaleX: 1 / n, y: 1 / n)).insetBy(dx: -1, dy: -1).integral
        let blurred = try keep(gaussianBlur(pyramid[level], sigma: Halation.reducedSigma(sigma, halvings: level)).cropped(to: reduced))
        let frame = extent.applying(CGAffineTransform(scaleX: 1 / n, y: 1 / n))
        let mean = try keep(blurred.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: frame)]))
        return (blurred.transformed(by: CGAffineTransform(scaleX: n, y: n)).cropped(to: extent), mean.clampedToExtent())
    }

    /// `image` blurred by a Gaussian of `sigma` pixels: below `Halation.exactBlurPixels` with the exact
    /// separable kernel `gaussianPass`, above with Core Image's.
    private func gaussianBlur(_ image: CIImage, sigma: Double) throws -> CIImage {
        guard sigma < Halation.exactBlurPixels else { return image.applyingGaussianBlur(sigma: sigma) }
        let radius = (4 * sigma).rounded(.up)
        func pass(_ input: CIImage, _ step: CIVector) throws -> CIImage {
            guard
                let output = gaussianPass.apply(
                    extent: input.extent, roiCallback: { _, rect in rect.insetBy(dx: -radius * step.x, dy: -radius * step.y) },
                    arguments: [input, step, sigma])
            else { throw EmulsionError.renderFailed }
            return output
        }
        return try pass(pass(image, CIVector(x: 1, y: 0)), CIVector(x: 0, y: 1))
    }

    /// `image` reflected at its edges, repeating without end, and its halvings: element i is halved
    /// i times, up to the largest of `levels`. When no level is 0 and the origin is even, the image
    /// is mirrored after the first halving, so no full-resolution mirror is kept (review B6). An odd
    /// width or height is first extended by its edge pixel (what the reflection puts there) to an
    /// even one; the halved image is then reflected about the original edge, half a pixel inside
    /// its last pixel's centre, which is exactly the halving of the reflected image. Element 0 is
    /// then not mirrored.
    private func mirroredPyramid(_ image: CIImage, levels: [Int]) throws -> [CIImage] {
        let e = image.extent
        let evenOrigin = [e.minX, e.minY].allSatisfy { $0.truncatingRemainder(dividingBy: 2) == 0 }
        var pyramid: [CIImage]
        if (levels.min() ?? 0) > 0 && evenOrigin {
            let padded = CGRect(x: e.minX, y: e.minY, width: (e.width / 2).rounded(.up) * 2, height: (e.height / 2).rounded(.up) * 2)
            let halved = image.clampedToExtent().cropped(to: padded).halved()
            let mirror = e.applying(CGAffineTransform(scaleX: 0.5, y: 0.5))
            pyramid = [image, try mirroredToInfinity(halved, about: mirror)]
        } else {
            pyramid = [try mirroredToInfinity(image, about: e)]
        }
        while pyramid.count <= levels.max() ?? 0 { pyramid.append(pyramid[pyramid.count - 1].halved()) }
        return pyramid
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
        return mirrored.insertingIntermediate(cache: false)
    }
}

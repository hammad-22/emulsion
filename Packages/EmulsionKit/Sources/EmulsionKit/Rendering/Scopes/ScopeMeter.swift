import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import EmulsionCore
import Metal
import MetalPerformanceShaders

/// What a scope plots.
public enum ScopeKind: CaseIterable, Sendable {
    /// Rec. 709 luma across the frame.
    case waveform
    /// Red, green and blue across the frame.
    case parade
    /// Rec. 709 Cb across, Cr up.
    case vectorscope
}

/// Measures a rendered frame on the GPU, in the sRGB code values the histogram uses. It reads the frame shown and
/// changes nothing. See NOTES.md, "ScopeMeter".
public actor ScopeMeter {
    public static let shared = ScopeMeter()

    private struct GPU {
        let device: any MTLDevice
        let queue: any MTLCommandQueue
        /// Converts between color spaces, working in linear light.
        let light: CIContext
        /// Does arithmetic on code values, converting nothing.
        let codes: CIContext
    }
    private var gpu: GPU?

    init() {}

    /// One density for the waveform and vectorscope; red, green and blue for the parade. Finishes even when
    /// cancelled, as `RGBHistogram.measure` does, because superseded frames are still shown during drags.
    public func measure(_ frame: CGImage, as kind: ScopeKind) async throws -> [ScopeDensity] {
        let gpu = try readyGPU()
        let columns = kind == .vectorscope ? ScopeDensity.levels : min(ScopeDensity.levels, frame.width)
        guard let commands = gpu.queue.makeCommandBuffer(), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw EmulsionError.renderFailed
        }
        let rgb = try texture(.rgba8Unorm, frame, gpu.device)
        try render(Self.opaque(frame), to: rgb, space, gpu.light, commands)
        var source = try image(rgb)
        if kind != .parade {
            // Through 8 bits, so luma, Cb and Cr are whole codes before they become cell numbers.
            let converted = try texture(.rgba8Unorm, frame, gpu.device)
            try render(Self.lumaAndChroma(source), to: converted, nil, gpu.codes, commands)
            source = try image(converted)
        }
        let cells = try texture(.r32Float, frame, gpu.device)
        let histogram = Self.cellHistogram(gpu.device)
        let results = try Self.cellNumbers(source, kind: kind, columns: columns).map { numbers in
            let length = histogram.histogramSize(forSourceFormat: .r32Float)
            guard let counts = gpu.device.makeBuffer(length: length, options: .storageModeShared) else {
                throw EmulsionError.renderFailed
            }
            try render(numbers, to: cells, nil, gpu.codes, commands)
            histogram.encode(to: commands, sourceTexture: cells, histogram: counts, histogramOffset: 0)
            return counts
        }
        let isMeasured = await withCheckedContinuation { finished in
            commands.addCompletedHandler { finished.resume(returning: $0.status == .completed) }
            commands.commit()
        }
        guard isMeasured else { throw EmulsionError.renderFailed }
        return results.map { ScopeDensity(columns: columns, counts: Self.counts($0, columns * ScopeDensity.levels)) }
    }

    /// The measured densities as images to draw: green luma, a trace in each channel's own color, or gray chroma.
    public func traces(of frame: CGImage, as kind: ScopeKind) async throws -> [CGImage] {
        let densities = try await measure(frame, as: kind)
        // A flat tone fills one cell per column; a twentieth of a column's pixels in one cell is already full brightness.
        let columnPixels = Double(frame.width * frame.height) / Double(densities[0].columns)
        // Chroma piles up at neutral instead, so a thousandth of the whole frame is.
        let full = kind == .vectorscope ? Double(frame.width * frame.height) / 1000 : columnPixels / 20
        let tints: [SIMD3<Double>] =
            switch kind {
            case .waveform: [SIMD3(0.55, 1, 0.65)]
            case .parade: [SIMD3(1, 0.3, 0.27), SIMD3(0.3, 1, 0.55), SIMD3(0.35, 0.58, 1)]
            case .vectorscope: [SIMD3(0.8, 1, 0.85)]
            }
        return try zip(densities, tints).map { density, tint in
            guard let trace = density.trace(red: tint.x, green: tint.y, blue: tint.z, fullBrightness: full) else {
                throw EmulsionError.renderFailed
            }
            return trace
        }
    }

    /// The frame painted by displayed luminance (`FalseColorZone`).
    public func falseColor(_ frame: CGImage) throws -> CGImage {
        let gpu = try readyGPU()
        guard let commands = gpu.queue.makeCommandBuffer(), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw EmulsionError.renderFailed
        }
        // Read back from exact codes: Core Image linearizes a CGImage's shadows up to 3% off, enough to move a zone's edge.
        let rgb = try texture(.rgba8Unorm, frame, gpu.device)
        try render(Self.opaque(frame), to: rgb, space, gpu.light, commands)
        commands.commit()
        // The texture's first row is Core Image's bottom one, as it was when rendered, so the photo stays upright.
        let source = try image(rgb, space)
        guard let painted = gpu.light.createCGImage(Self.painted(source), from: source.extent, format: .RGBA8, colorSpace: space)
        else { throw EmulsionError.renderFailed }
        return painted
    }

    private func readyGPU() throws -> GPU {
        if let gpu { return gpu }
        guard let device = MTLCreateSystemDefaultDevice(), MPSSupportsMTLDevice(device), let queue = device.makeCommandQueue(),
            let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        else { throw EmulsionError.renderFailed }
        let options: [CIContextOption: Any] = [.workingFormat: CIFormat.RGBAf, .cacheIntermediates: false]
        let ready = GPU(
            device: device, queue: queue,
            light: CIContext(mtlCommandQueue: queue, options: options.merging([.workingColorSpace: linear]) { $1 }),
            codes: CIContext(mtlCommandQueue: queue, options: options.merging([.workingColorSpace: NSNull()]) { $1 }))
        gpu = ready
        return ready
    }

    private func texture(_ format: MTLPixelFormat, _ frame: CGImage, _ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: frame.width, height: frame.height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw EmulsionError.renderFailed }
        return texture
    }

    private func image(_ texture: any MTLTexture, _ space: CGColorSpace? = nil) throws -> CIImage {
        guard let image = CIImage(mtlTexture: texture, options: [.colorSpace: space ?? NSNull()]) else { throw EmulsionError.renderFailed }
        return image
    }

    private func render(
        _ image: CIImage, to texture: any MTLTexture, _ space: CGColorSpace?, _ context: CIContext, _ commands: any MTLCommandBuffer
    ) throws {
        let destination = CIRenderDestination(mtlTexture: texture, commandBuffer: commands)
        destination.colorSpace = space
        // Dithering would move pixels between codes.
        destination.isDithered = false
        _ = try context.startTask(toRender: image, to: destination)
    }
}

extension ScopeMeter {
    /// Rec. 709 luma weights (ITU-R BT.709-6, item 3.2), used on code values for luma and on linear light for luminance.
    private static let luma = SIMD3(0.2126, 0.7152, 0.0722)
    /// Rec. 709 color difference divisors (ITU-R BT.709-6, item 3.3).
    private static let blueDifference = 1.8556
    private static let redDifference = 1.5748
    /// The code both color differences have at neutral, as in 8-bit video.
    public static let neutralChroma = 128
    private static let maxCode = 255.0

    /// Where a color (sRGB code values, 0 to 1) falls on the vectorscope.
    public static func chroma(red: Double, green: Double, blue: Double) -> (cb: Double, cr: Double) {
        let y = (luma * SIMD3(red, green, blue)).sum()
        return (
            (blue - y) / blueDifference * maxCode + Double(neutralChroma), (red - y) / redDifference * maxCode + Double(neutralChroma)
        )
    }

    /// An original can have transparency; it counts as black behind the photo, as in the histogram.
    private static func opaque(_ frame: CGImage) -> CIImage {
        let image = CIImage(cgImage: frame)
        return image.composited(over: CIImage(color: .black).cropped(to: image.extent))
    }

    /// Luma, Cb and Cr in the red, green and blue channels.
    private static func lumaAndChroma(_ rgb: CIImage) -> CIImage {
        let neutral = Double(neutralChroma) / maxCode
        return matrix(
            rgb, red: luma, green: (SIMD3(0, 0, 1) - luma) / blueDifference, blue: (SIMD3(1, 0, 0) - luma) / redDifference,
            bias: SIMD3(0, neutral, neutral))
    }

    /// One image per density, each pixel holding the number of the cell it counts in, plus ½ so rounding can't move it.
    private static func cellNumbers(_ source: CIImage, kind: ScopeKind, columns: Int) throws -> [CIImage] {
        let half = SIMD3(repeating: 0.5)
        if kind == .vectorscope {
            let number = SIMD3(0, Double(ScopeDensity.levels), 1) * maxCode
            return [matrix(source, red: number, green: number, blue: number, bias: half)]
        }
        let starts = try columnStarts(columns, over: source.extent)
        let channels: [SIMD3<Double>] = kind == .waveform ? [SIMD3(1, 0, 0)] : [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)]
        return channels.map { channel in
            let level = channel * maxCode
            let add = CIFilter.additionCompositing()
            add.inputImage = matrix(source, red: level, green: level, blue: level, bias: half)
            add.backgroundImage = starts
            return add.outputImage ?? source
        }
    }

    /// The first cell number of each pixel's column.
    private static func columnStarts(_ columns: Int, over extent: CGRect) throws -> CIImage {
        let pixels = (0..<columns).flatMap { column in
            let start = Float(column * ScopeDensity.levels)
            return [start, start, start, 0]
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        return CIImage(
            bitmapData: data, bytesPerRow: data.count, size: CGSize(width: columns, height: 1), format: .RGBAf, colorSpace: nil
        )
        .samplingNearest()
        .transformed(by: CGAffineTransform(scaleX: extent.width / CGFloat(columns), y: extent.height))
    }

    private static func cellHistogram(_ device: any MTLDevice) -> MPSImageHistogram {
        let cells = ScopeDensity.levels * ScopeDensity.levels
        var info = MPSImageHistogramInfo(
            numberOfHistogramEntries: cells, histogramForAlpha: false, minPixelValue: .zero,
            maxPixelValue: vector_float4(repeating: Float(cells)))
        return MPSImageHistogram(device: device, histogramInfo: &info)
    }

    private static func counts(_ buffer: any MTLBuffer, _ count: Int) -> [UInt32] {
        Array(UnsafeBufferPointer(start: buffer.contents().bindMemory(to: UInt32.self, capacity: count), count: count))
    }

    /// Starts at the darkest zone's color and lays each brighter zone over it wherever luminance reaches that zone.
    private static func painted(_ frame: CIImage) -> CIImage {
        let luminance = matrix(frame, red: luma, green: luma, blue: luma, bias: .zero)
        return FalseColorZone.all.reduce(luminance) { painted, zone in
            let color = CIImage(color: CIColor(red: zone.red, green: zone.green, blue: zone.blue)).cropped(to: frame.extent)
            guard let lowerLuminance = zone.lowerLuminance else { return color }
            let reached = CIFilter.colorThreshold()
            reached.inputImage = luminance
            reached.threshold = Float(lowerLuminance)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = color
            blend.backgroundImage = painted
            blend.maskImage = reached.outputImage
            return blend.outputImage ?? painted
        }
    }

    private static func matrix(
        _ image: CIImage, red: SIMD3<Double>, green: SIMD3<Double>, blue: SIMD3<Double>, bias: SIMD3<Double>
    ) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: red.x, y: red.y, z: red.z, w: 0)
        filter.gVector = CIVector(x: green.x, y: green.y, z: green.z, w: 0)
        filter.bVector = CIVector(x: blue.x, y: blue.y, z: blue.z, w: 0)
        filter.biasVector = CIVector(x: bias.x, y: bias.y, z: bias.z, w: 0)
        return filter.outputImage ?? image
    }
}

import AVFoundation
import CoreImage
import EmulsionFixtures
import Testing
import simd

@testable import EmulsionCore

struct VideoFixtureCase: CustomTestStringConvertible, Sendable {
    let space: InputColorSpace
    let codec: VideoFixtures.Codec
    let range: SignalRange

    let references: [ColorReferences.VideoSample]

    init(space: InputColorSpace, codec: VideoFixtures.Codec, range: SignalRange) {
        (self.space, self.codec, self.range) = (space, codec, range)
        let samples = (try? ColorReferences.videoSamples()) ?? []
        references = samples.filter { $0.space == space && $0.signal.range == range }
    }

    var testDescription: String { "\(space.title) \(codec) \(range)" }

    static let spaces: [InputColorSpace] = [.sLog3SGamut3Cine, .arriLogC3, .vLog, .appleLog, .appleLog2, .hlgRec2020]
    /// ProRes has no full-range coding.
    static let all = spaces.flatMap { space in
        [(VideoFixtures.Codec.hevcMain10, SignalRange.legal), (.hevcMain10, .full), (.proRes422HQ, .legal)]
            .map { VideoFixtureCase(space: space, codec: $0, range: $1) }
    }

    /// The makers' other logs have no tag.
    var logTag: String? {
        switch space {
        case .appleLog: kCVImageBufferLogTransferFunction_AppleLog as String
        case .appleLog2: kCVImageBufferLogTransferFunction_AppleLog2 as String
        default: nil
        }
    }

    func movieFrame() async throws -> CVPixelBuffer {
        let tag = references[0].signal.matrix == .bt2020 ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
        return try await VideoFixtures.roundTrip(
            references.map { SIMD3(truncatingIfNeeded: $0.code) }, codec: codec, fullRange: range == .full, matrixTag: tag,
            logTag: logTag)
    }
}

/// Serialized: parallel AVAssetReaders starve the concurrency pool (observed deadlock).
@Suite(.serialized)
struct VideoSignalTests {
    static func matches(_ value: SIMD3<Double>, _ reference: SIMD3<Double>, tolerance: Double = 1e-3) -> Bool {
        (0..<3).allSatisfy { abs(value[$0] - reference[$0]) <= tolerance * max(1, abs(reference[$0])) }
    }

    static func decodedPatches(_ frame: CVPixelBuffer, as space: InputColorSpace, signal: VideoSignal? = nil) throws -> [SIMD3<Double>] {
        let scene = try EmulsionTestCase.sharedRenderer.developer.scene(fromYCbCr: frame, as: space, signal: signal)
        let pixels = Fixtures.linear(scene.image)
        let width = Int(scene.size.width)
        return (0..<width / VideoFixtures.patchSize).map {
            let (x, y) = VideoFixtures.center(ofPatch: $0)
            return pixels[y * width + x]
        }
    }

    @Test("The Swift mirror decodes every reference patch")
    func mirrorMatchesColourScience() throws {
        let samples = try ColorReferences.videoSamples()
        try #require(samples.count == VideoFixtureCase.spaces.count * 2 * 3)
        for sample in samples {
            let transform = CurveInputTransform(ycbcrIn: sample.signal, sampleUnitsPerCode: 1, for: sample.space)
            let curveInput = transform.apply(SIMD3(sample.code))
            let camera = SIMD3(curveInput.indices.map { ColorMath.decode(curveInput[$0], curve: sample.space.curve) })
            ColorReferences.expectMatch(
                sample.space.toWorking * camera, sample.working, ColorReferences.mirrorTolerance, sample.testDescription)
        }
    }

    @Test("10-bit HEVC and ProRes frames decode to the colour-science references", arguments: VideoFixtureCase.all)
    func fixtureDecodesReferences(_ fixture: VideoFixtureCase) async throws {
        let frame = try await fixture.movieFrame()
        let layout = try #require(YCbCrLayout(frame))
        let signal = VideoSignal(frame: frame, layout: layout, fallbackMatrix: fixture.references[0].signal.matrix.other)
        #expect(signal == fixture.references[0].signal)
        #expect(InputColorSpace(taggedIn: frame) == (fixture.logTag == nil ? nil : fixture.space))
        for (decoded, reference) in zip(try Self.decodedPatches(frame, as: fixture.space), fixture.references) {
            ColorReferences.expectMatch(decoded, reference.working, ColorReferences.kernelTolerance, reference.testDescription)
        }
    }

    /// Measured against Core Image's own conversion: 1e-5 legal, 2e-4 full (docs/CONSTANTS.md).
    @Test(
        "Y′CbCr conversion agrees with Core Image's own",
        arguments: VideoFixtureCase.all.filter { $0.space == .appleLog || $0.space == .sLog3SGamut3Cine })
    func conversionMatchesCoreImage(_ fixture: VideoFixtureCase) async throws {
        let frame = try await fixture.movieFrame()
        let ours = try Self.decodedPatches(frame, as: .linearP3)
        let coreImage = Fixtures.linear(CIImage(cvPixelBuffer: frame, options: [.colorSpace: NSNull()]))
        let width = CVPixelBufferGetWidth(frame)
        for (i, decoded) in ours.enumerated() {
            let (x, y) = VideoFixtures.center(ofPatch: i)
            let expected = InputColorSpace.linearP3.toWorking * coreImage[y * width + x]
            let tolerance = fixture.range == .legal ? 1e-5 : 3e-4
            #expect(Self.matches(decoded, expected, tolerance: tolerance), "patch \(i): \(decoded) vs \(expected)")
        }
    }

    @Test("A wrong range or matrix assumption misses the references", arguments: VideoFixtureCase.spaces)
    func wrongAssumptionFails(_ space: InputColorSpace) async throws {
        let fixture = VideoFixtureCase(space: space, codec: .hevcMain10, range: .legal)
        let frame = try await fixture.movieFrame()
        let right = fixture.references[0].signal
        let wrongRange = VideoSignal(range: .full, matrix: right.matrix)
        let wrongMatrix = VideoSignal(range: right.range, matrix: right.matrix.other)
        let references = fixture.references.map(\.working)
        let white = try Self.decodedPatches(frame, as: space, signal: wrongRange)[1]
        #expect(!Self.matches(white, references[1], tolerance: 1e-2), "\(white)")
        let chroma = try Self.decodedPatches(frame, as: space, signal: wrongMatrix)[2]
        #expect(!Self.matches(chroma, references[2], tolerance: 1e-2), "\(chroma)")
    }
}

extension YCbCrMatrix {
    var other: YCbCrMatrix { self == .bt709 ? .bt2020 : .bt709 }
}

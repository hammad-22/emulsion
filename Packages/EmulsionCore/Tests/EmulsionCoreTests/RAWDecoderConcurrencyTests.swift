import CoreImage
import EmulsionFixtures
import Foundation
import Synchronization
import Testing

@testable import EmulsionCore

/// RAW decoders made and developed at once on one renderer, as parallel tests do, while two more threads render
/// through it (MOV-166). Every develop must match the same develop made alone, bit for bit. With each develop clearing
/// the shared caches during the others' renders, a run could flip and from then on develop differently by up to 2^-7:
/// 2 of 25 runs at 40 rounds, 3 of 31 with the extra threads clearing caches (macOS 27.2). One round is a CI smoke
/// check, not proof; `EMULSION_STRESS_ROUNDS=40` repeats the measurement (docs/ENGINE.md).
struct RAWDecoderConcurrencyTests {
    static var renderer: Renderer { EmulsionTestCase.sharedRenderer }

    static let whiteBalances: [CameraWhiteBalance?] = [
        nil, CameraWhiteBalance(temperature: 3200, tint: -50), CameraWhiteBalance(temperature: 6500, tint: 50),
    ]

    struct Job: Sendable {
        let mosaic: SyntheticDNG.Mosaic
        let maxDimension: CGFloat?
        /// Reads Apple's lazy decode (`RAWDecoder.decode`) instead of the develop's buffer, as the precision tests do.
        let readsTheDecode: Bool
    }

    static let jobs: [Job] = SyntheticDNG.Mosaic.allCases.flatMap { mosaic in
        [nil, 256].flatMap { size in [false, true].map { Job(mosaic: mosaic, maxDimension: size, readsTheDecode: $0) } }
    }

    /// Develops running at once, each a decoder made and developed at every white balance.
    static let concurrentDevelops = 12

    static func develops(_ job: Job) throws -> [[SIMD3<Double>]] {
        guard let decoder = renderer.developer.rawDecoder(RAWDecoderTests.file(job.mosaic), maxDimension: job.maxDimension)
        else { throw EmulsionError.unsupportedPhoto }
        return try whiteBalances.map { whiteBalance in
            let developed =
                job.readsTheDecode ? try decoder.decode(whiteBalance: whiteBalance) : try decoder.negative(whiteBalance: whiteBalance)
            return Fixtures.linear(developed.image)
        }
    }

    @Test func concurrentDevelopsMatchADevelopMadeAlone() throws {
        let references = try Self.jobs.map(Self.develops)
        let rounds = TestEnvironment.stressRounds.value.flatMap { Int($0) } ?? 1
        let rendering = Mutex(true)
        let otherRenders = (0..<2).map { _ in
            Thread {
                let small = SceneFixtures.flat(0.18, width: 64, height: 64)
                while rendering.withLock({ $0 }) { _ = try? Self.renderer.cgImage(small) }
            }
        }
        otherRenders.forEach { $0.start() }
        let differing = Mutex(0)
        let failed = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: Self.concurrentDevelops * rounds) { i in
            let index = i % Self.jobs.count
            do {
                if try Self.develops(Self.jobs[index]) != references[index] { differing.withLock { $0 += 1 } }
            } catch {
                failed.withLock { $0 += 1 }
            }
        }
        rendering.withLock { $0 = false }
        let total = Self.concurrentDevelops * rounds
        #expect(differing.withLock { $0 } == 0, "\(differing.withLock { $0 }) of \(total) develops differ from the same develop made alone")
        #expect(failed.withLock { $0 } == 0, "\(failed.withLock { $0 }) of \(total) develops threw")
    }
}

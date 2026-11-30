import CoreImage
import EmulsionFixtures
import Foundation
import Synchronization
import Testing

@testable import EmulsionCore

/// RAW decoders made and developed at once on one renderer while two more threads render through it, each develop
/// matching the same develop made alone bit for bit (MOV-166, docs/ENGINE.md). One round on CI is a smoke check;
/// `EMULSION_STRESS_ROUNDS=40` repeats the measurement.
struct RAWDecoderConcurrencyTests {
    /// Its own, so the other suites' renders never queue behind this test's.
    static let renderer = try? Renderer()

    struct Job: Sendable {
        let mosaic: SyntheticDNG.Mosaic
        let maxDimension: CGFloat?
        /// Reads Apple's lazy decode (`RAWDecoder.decode`) instead of the develop's buffer, as the precision tests do.
        let readsTheDecode: Bool
    }

    static let jobs: [Job] = SyntheticDNG.Mosaic.allCases.flatMap { mosaic in
        [nil, 256].flatMap { size in [false, true].map { Job(mosaic: mosaic, maxDimension: size, readsTheDecode: $0) } }
    }

    static let files = Dictionary(uniqueKeysWithValues: SyntheticDNG.Mosaic.allCases.map { ($0, RAWDecoderTests.file($0)) })

    /// Every white balance a kept decoder goes through, back to as shot at the end.
    static func develops(_ job: Job, renderer: Renderer) throws -> [[SIMD3<Double>]] {
        guard let data = files[job.mosaic], let decoder = renderer.developer.rawDecoder(data, maxDimension: job.maxDimension)
        else { throw EmulsionError.unsupportedPhoto }
        return try RAWDecoderTests.whiteBalances.map { whiteBalance in
            let developed =
                job.readsTheDecode ? try decoder.decode(whiteBalance: whiteBalance) : try decoder.negative(whiteBalance: whiteBalance)
            return Fixtures.linear(developed.image)
        }
    }

    /// Real threads, not tasks: parallel test suites render from many threads at once, as this does.
    @Test func concurrentDevelopsMatchADevelopMadeAlone() throws {
        let renderer = try #require(Self.renderer)
        let references = try Self.jobs.map { try Self.develops($0, renderer: renderer) }
        let rounds = TestEnvironment.stressRounds.value.flatMap { Int($0) } ?? 1
        let rendering = Atomic(true)
        let otherRenders = (0..<2).map { _ in
            Thread {
                let small = SceneFixtures.flat(0.18, width: 64, height: 64)
                while rendering.load(ordering: .relaxed) { _ = try? renderer.cgImage(small) }
            }
        }
        for thread in otherRenders { thread.start() }
        let total = Self.jobs.count * rounds
        let differing = Atomic(0)
        let failed = Atomic(0)
        DispatchQueue.concurrentPerform(iterations: total) { i in
            let index = i % Self.jobs.count
            do {
                if try Self.develops(Self.jobs[index], renderer: renderer) != references[index] {
                    differing.add(1, ordering: .relaxed)
                }
            } catch {
                failed.add(1, ordering: .relaxed)
            }
        }
        rendering.store(false, ordering: .relaxed)
        let differed = differing.load(ordering: .relaxed)
        let threw = failed.load(ordering: .relaxed)
        #expect(differed == 0, "\(differed) of \(total) develops differ from the same develop made alone")
        #expect(threw == 0, "\(threw) of \(total) develops threw")
    }
}

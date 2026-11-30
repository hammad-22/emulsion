import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

struct HighlightEnergyMapTests {
    private static let clip = HighlightTruthScenes.clipLevel
    private static let energy = Halation.clippedRange(clipLevel: clip)

    @Test func cellStopsAddBackExactlyTheMeasuredExcess() throws {
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrameStops: 8, addsNoise: false)
        #expect(capture.map.width == scene.width && capture.map.height == scene.height)
        var checked = 0
        for y in 0..<scene.height {
            for x in 0..<scene.width {
                let s = SIMD3<Double>(capture.main[y * scene.width + x])
                let w = Halation.clippedWeight(s, energy: Self.energy)
                guard w > 0 else { continue }
                let stops = capture.map.cell(atPixelX: x, y: y).stops
                let added = w * s * (SIMD3(exp2(stops.x), exp2(stops.y), exp2(stops.z)) - 1)
                let excess = w * (SIMD3<Double>(scene.truth[y * scene.width + x]) - s)
                for c in 0..<3 { #expect(abs(added[c] - excess[c]) <= 1e-4 * excess[c]) }
                checked += 1
            }
        }
        #expect(checked > 1000)
    }

    @Test func unclippedSceneGivesAnEmptyMap() {
        let map = HighlightTruthScenes.whiteSurface().capture(darkFrameStops: 6, addsNoise: false).map
        #expect(map.values.allSatisfy { $0 == 0 })
        #expect(map.clippedShare == 0 && !map.hasLowerBounds)
    }

    @Test func coarseMapKeepsASmallLampsEnergy() {
        let (width, height, radius) = (2048, 64, 3)
        let truth = (0..<width * height).map { i -> SIMD3<Float> in
            let (dx, dy) = (i % width - 1001, i / width - 30)
            return dx * dx + dy * dy <= radius * radius
                ? SIMD3(1, 0.6, 0.25) * Float(HighlightTruthScenes.level(9)) : SIMD3(repeating: 0.01)
        }
        let scene = truth.map { simd_min($0, SIMD3(repeating: Float(Self.clip))) }
        let map = HighlightEnergyMap.measured(
            scene: scene, trueLight: truth, saturated: Array(repeating: false, count: truth.count), width: width, height: height,
            clipLevel: Self.clip, source: .darkFrame, ceilingStops: 8)
        #expect(HighlightEnergyMap.blockSize(width: width, height: height) == 2)
        #expect(map.width == 1024 && map.height == 32)
        var recovered = SIMD3<Double>.zero
        var excess = SIMD3<Double>.zero
        for y in 0..<height {
            for x in 0..<width {
                let s = SIMD3<Double>(scene[y * width + x])
                let w = Halation.clippedWeight(s, energy: Self.energy)
                let stops = map.cell(atPixelX: x, y: y).stops
                recovered += w * s * (SIMD3(exp2(stops.x), exp2(stops.y), exp2(stops.z)) - 1)
                excess += w * (SIMD3<Double>(truth[y * width + x]) - s)
            }
        }
        for c in 0..<3 { #expect(abs(recovered[c] - excess[c]) <= 1e-4 * excess[c]) }
    }

    /// The share is V/U over the 3×3 cell neighbourhood: 1 where every clipped measurement around saturated, 0 where none did.
    @Test func lowerBoundShareMarksWhereTheDarkFrameClipped() {
        let scene = HighlightTruthScenes.nightLamps()
        let capture = scene.capture(darkFrameStops: 3, addsNoise: false)
        let trueLight = scene.truth.map { SIMD3<Double>($0) }
        var (whole, none, mixed) = (0, 0, 0)
        for y in 1..<scene.height - 1 {
            for x in 1..<scene.width - 1 {
                guard Halation.clippedWeight(SIMD3(capture.main[y * scene.width + x]), energy: Self.energy) > 0 else { continue }
                let around = (-1...1).flatMap { j in (-1...1).map { i in (y + j) * scene.width + x + i } }
                    .filter { Halation.clippedWeight(trueLight[$0], energy: Self.energy) > 0 }
                let share = capture.map.cell(atPixelX: x, y: y).lowerBoundShare
                if around.allSatisfy({ capture.saturated[$0] }) {
                    #expect(abs(share - 1) < 1e-6)
                    whole += 1
                } else if !around.contains(where: { capture.saturated[$0] }) {
                    #expect(share == 0)
                    none += 1
                } else {
                    #expect(share > 0 && share < 1)
                    mixed += 1
                }
            }
        }
        print("HIGHLIGHT lower bound: \(whole) pixels whole, \(none) none, \(mixed) mixed")
        #expect(whole > 1000 && capture.map.hasLowerBounds)
    }

    @Test(arguments: [0.0, 0.5, 1.0]) func lowerBoundSourceIsTheLargerWhereTheMeasurementSaturated(share: Double) {
        let measured = SIMD3<Double>(3, 9.5, 0)
        let estimated = SIMD3<Double>(8.8, 2, 0)
        let source = Halation.lowerBoundSource(measured: measured, estimated: estimated, lowerBoundShare: share)
        #expect(simd_distance(source, measured + (SIMD3(8.8, 9.5, 0) - measured) * share) < 1e-12)
    }

    /// The true light of a fully clipped pixel, none added under the clip, and the cap keeping the added light's hue.
    @Test func trueLightRestoresAFullyClippedPixel() {
        let scene = SIMD3(repeating: Self.clip)
        let clipped = Halation.clippedLight(scene, energy: Self.energy)
        let source = Halation.trueLight(scene, clippedLight: clipped, stops: SIMD3(2, 1, 0))
        #expect(simd_distance(source, scene * SIMD3(4, 2, 1)) < 1e-12)
        let below = scene * 0.5
        #expect(
            Halation.trueLight(below, clippedLight: Halation.clippedLight(below, energy: Self.energy), stops: SIMD3(repeating: 5))
                == below)
        let capped = Halation.trueLight(scene, clippedLight: clipped, stops: SIMD3(15, 14, 0))
        let addedRatio = (capped.x - scene.x) / (capped.y - scene.y)
        #expect(abs(capped.max() - Halation.maxTrueLight) < 1e-9 && abs(addedRatio - (exp2(15) - 1) / (exp2(14) - 1)) < 1e-9)
    }

    /// A light that moved between the frames gets nothing (not the estimate), and counts as unmatched.
    @Test func lightWithNoCounterpartGetsNoStops() {
        let (width, height) = (64, 48)
        func lamp(at cx: Int) -> [SIMD3<Float>] {
            (0..<width * height).map { i in
                abs(i % width - cx) <= 2 && abs(i / width - 24) <= 2 ? SIMD3(repeating: Float(16 * Self.clip)) : SIMD3(repeating: 0.01)
            }
        }
        let truth = lamp(at: 12)
        let map = HighlightEnergyMap.measured(
            scene: truth.map { simd_min($0, SIMD3(repeating: Float(Self.clip))) }, trueLight: lamp(at: 50),
            saturated: Array(repeating: false, count: truth.count), width: width, height: height, clipLevel: Self.clip,
            source: .darkFrame, ceilingStops: 8)
        #expect(map.cell(atPixelX: 12, y: 24).stops == .zero)
        #expect(map.unmatchedShare == 1)
    }

    @Test func codingRoundTripsWithinQuantization() throws {
        let map = HighlightTruthScenes.nightLamps().capture(darkFrameStops: 5, addsNoise: true).map
        let decoded = try HighlightEnergyMap(encoded: map.encoded())
        #expect(decoded.width == map.width && decoded.height == map.height && decoded.source == map.source)
        #expect(decoded.ceilingStops == map.ceilingStops && decoded.clippedShare == map.clippedShare)
        #expect(decoded.lowerBoundShare == map.lowerBoundShare && decoded.unmatchedShare == map.unmatchedShare)
        #expect(decoded.imageWidth == map.imageWidth && decoded.imageHeight == map.imageHeight)
        for (i, (a, b)) in zip(map.values, decoded.values).enumerated() {
            let quantum: Float = i % 4 == 3 ? 1 / 65535 : 1 / 4096
            #expect(abs(a - b) <= quantum / 2 + 1e-6)
        }
        #expect(try HighlightEnergyMap(encoded: decoded.encoded()) == decoded)
    }

    @Test func corruptedOrTruncatedDataThrows() throws {
        let data = try HighlightTruthScenes.nightLantern().capture(darkFrameStops: 6, addsNoise: false).map.encoded()
        var wrongMagic = data
        wrongMagic[0] ^= 0xFF
        var wrongVersion = data
        wrongVersion[4] = 2
        var wrongHeaderLength = data
        wrongHeaderLength[6] ^= 0xFF
        for broken in [Data(), data.prefix(5), data.prefix(data.count / 2), data.dropLast(), wrongMagic, wrongVersion, wrongHeaderLength] {
            #expect(throws: EmulsionError.unreadableHighlightEnergyMap) { try HighlightEnergyMap(encoded: Data(broken)) }
        }
    }

    /// Size checks come before decompressing: a payload that inflates past the header's size, or a file larger
    /// than the largest map, is rejected (a hostile file could otherwise inflate about 1000:1).
    @Test func oversizedOrWrongSizePayloadsThrow() throws {
        let map = HighlightTruthScenes.nightLantern().capture(darkFrameStops: 6, addsNoise: false).map
        let data = try map.encoded()
        let expected = map.width * map.height * 4 * 2
        let headerEnd = 10 + (0..<4).reduce(0) { $0 | Int(data[6 + $1]) << (8 * $1) }
        func file(payloadBytes count: Int) throws -> Data {
            data.prefix(headerEnd) + (try (Data(count: count) as NSData).compressed(using: .zlib) as Data)
        }
        #expect(throws: Never.self) { try HighlightEnergyMap(encoded: file(payloadBytes: expected)) }
        for broken in [
            try file(payloadBytes: expected - 2), try file(payloadBytes: expected + 2), try file(payloadBytes: 64 << 20),
            data + Data(count: HighlightEnergyMap.maxEncodedBytes),
        ] {
            #expect(throws: EmulsionError.unreadableHighlightEnergyMap) { try HighlightEnergyMap(encoded: broken) }
        }
    }

    @Test func imageMatchesTheCells() throws {
        let map = HighlightTruthScenes.nightLamps().capture(darkFrameStops: 5, addsNoise: true).map
        let image = map.image
        #expect(image.extent == CGRect(x: 0, y: 0, width: map.width, height: map.height))
        let context = CIContext(options: [.workingColorSpace: NSNull(), .workingFormat: CIFormat.RGBAf])
        var pixels = [Float](repeating: 0, count: map.width * map.height * 4)
        context.render(image, toBitmap: &pixels, rowBytes: map.width * 16, bounds: image.extent, format: .RGBAf, colorSpace: nil)
        // The bitmap's first row is the image's top row, which is the map's first row.
        var mismatches = 0
        for y in 0..<map.height {
            for x in 0..<map.width {
                let i = (y * map.width + x) * 4
                let (stops, share) = map.cell(x: x, y: y)
                let read = SIMD4(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]), Double(pixels[i + 3]))
                if simd_distance(read, SIMD4(stops, share)) > 1e-5 { mismatches += 1 }
            }
        }
        #expect(mismatches == 0)
        #expect(map.values.contains { $0 > 0 })
        #expect(map.previewImage.extent == image.extent)
    }
}

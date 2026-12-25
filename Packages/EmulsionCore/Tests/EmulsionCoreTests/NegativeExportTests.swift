import CoreImage
import EmulsionFixtures
import Foundation
import Testing
import simd

@testable import EmulsionCore

/// The negative as a Cineon DPX and the print as a LUT (MOV-183).
@Suite struct NegativeExportTests {
    static let renderer = EmulsionTestCase.sharedRenderer

    /// Everything the split carries: halation, rating and scan toning (the curated look), printer lights, exposure and Color.
    static let looks: [String: Adjustments] = [
        "neutral": .neutral,
        "graded": RegressionCase.adjust {
            ($0.exposure, $0.warmth, $0.tint, $0.color, $0.halation) = (0.7, 0.3, -0.2, 0.4, 0.6)
        },
        "tungsten800": RegressionCase.adjust(CuratedLooks.tungsten800) { ($0.grain, $0.highlights, $0.shadows) = (0, 0, 0) },
    ]

    struct RoundTrip: CustomTestStringConvertible, Sendable {
        let scene: String
        let look: String
        var testDescription: String { "\(scene), \(look)" }
    }
    static let scenes: [String: @Sendable () throws -> CIImage] = [
        "wedge": { SceneFixtures.wedge().image }, "chart24": { SceneFixtures.chart24() },
        "primaries": { SceneFixtures.primaries() }, "skin": { SceneFixtures.skinLike() },
        "iphone": { try RealScene.iphone12ProRAW.image() }, "pixel": { try RealScene.pixel8ProDNG.image() },
    ]
    static let roundTrips = scenes.keys.sorted().flatMap { scene in looks.keys.sorted().map { RoundTrip(scene: scene, look: $0) } }
    static let luts = Result { try looks.mapValues { ParsedCube(try renderer.printLUT($0)) } }

    /// How a pixel's light reaches the DPX.
    enum Path: CaseIterable { case carried, outsideLayerGamut, pastCineonRange }

    /// ΔE00 of the DPX through the LUT against the direct render, per pixel, by how its light reached the DPX.
    static func differences(_ scene: String, _ look: String) throws -> [Path: [Double]] {
        let adjustments = try #require(looks[look])
        let model = adjustments.model
        let image = try #require(scenes[scene])
        let negative = Negative(image: try image(), contract: .sceneReferred)
        let file = ParsedDPX(try renderer.negativeDPX(negative, adjustments))
        let direct = Fixtures.encodedFloats(try renderer.render(negative, adjustments), space: Renderer.outputSpace)
        let light = Fixtures.encodedFloats(negative.image, space: linearP3)
        let lut = try #require(try luts.get()[look])
        var differences: [Path: [Double]] = [:]
        for (index, codes) in file.codes.enumerated() {
            // Fixtures read the bottom row first, DPX the top.
            let source = (file.height - 1 - index / file.width) * file.width + index % file.width
            let exposure = model.sensitivity * FilmModel.saturated(light[source], adjustments.printSaturation)
            let path: Path =
                codes.max() >= CineonLog.maximumCode
                ? .pastCineonRange : exposure.min() <= FilmModel.layerExposureFloor ? .outsideLayerGamut : .carried
            differences[path, default: []].append(ColorDifference.deltaE2000(displayP3: lut.apply(codes), direct[source]))
        }
        return differences.mapValues { $0.sorted() }
    }

    /// The limits docs/ENGINE.md states ("Negative and print apart"). Light outside the layers' gamut loses what the
    /// clamped exposure can't carry, so it gets a looser one; light past code 1023 is clipped by the format, so none.
    @Test(arguments: roundTrips) func negativeThroughTheLUTIsTheDirectPrint(_ trip: RoundTrip) throws {
        let differences = try Self.differences(trip.scene, trip.look)
        for path in Path.allCases {
            guard let values = differences[path], let largest = values.last else { continue }
            let mean = values.reduce(0, +) / Double(values.count)
            print("MOV-183 \(trip) \(path): \(values.count) pixels, mean \(mean), p99 \(values[values.count * 99 / 100]), max \(largest)")
            switch path {
            case .carried: #expect(mean <= 0.3 && largest <= 1.5)
            case .outsideLayerGamut: #expect(largest <= 6)
            case .pastCineonRange: break
            }
        }
    }

    // MARK: The negative

    static let linearP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    /// Linear P3 light, 4 × 3 from the top left: every pixel differs, so a flipped or swapped axis or channel shows.
    static let light: [SIMD3<Double>] = [
        [0.18, 0.18, 0.18], [0.9, 0.9, 0.9], [0.02, 0.02, 0.02], [0, 0, 0],
        [0.6, 0.08, 0.05], [0.07, 0.5, 0.1], [0.04, 0.07, 0.7], [0.5, 0.45, 0.05],
        [0.35, 0.22, 0.15], [0.05, 0.4, 0.45], [2.5, 1.2, 0.4], [4, 4, 4],
    ]
    static let lightWidth = 4
    static let patches = Negative(
        image: Fixtures.image(width: lightWidth, height: light.count / lightWidth, space: linearP3) { x, y in
            SIMD3<Float>(light[(light.count / lightWidth - 1 - y) * lightWidth + x])
        }, contract: .sceneReferred)

    @Test func fileIsA10BitPrintingDensityDPX() throws {
        let file = ParsedDPX(try Self.renderer.negativeDPX(Self.patches, .neutral))
        #expect(file.text(0, 4) == "SDPX")
        #expect(file.text(8, 8) == "V2.0")
        #expect(file.u32(4) == 8192 && file.u32(808) == 8192, "image data offset")
        #expect(Int(file.u32(16)) == file.bytes.count && file.bytes.count == 8192 + 12 * 4, "file size")
        #expect(file.width == 4 && file.height == 3)
        #expect(file.u16(768) == 0 && file.u16(770) == 1, "left to right, top to bottom; one element")
        #expect(Array(file.bytes[800..<804]) == [50, 1, 1, 10], "R, G, B; printing density transfer and colorimetry; 10 bits")
        #expect(file.u16(804) == 1 && file.u16(806) == 0, "method A, not run-length encoded")
        #expect(file.u32(792) == 1023 && Float(bitPattern: file.u32(796)) == 2.048, "code 1023 is 2.048 density over code 0")
    }

    @Test func codesAreTheModelsPrintingDensityInCineonLog() throws {
        let adjustments = try #require(Self.looks["graded"])
        let edit = RegressionCase.adjust(adjustments) { $0.halation = 0 }
        let model = edit.model
        let codes = ParsedDPX(try Self.renderer.negativeDPX(Self.patches, edit)).codes
        #expect(codes.count == Self.light.count)
        for (light, code) in zip(Self.light, codes) {
            let exposed = FilmModel.saturated(light * pow(2, edit.exposure + edit.ratingStops), edit.printSaturation)
            let expected = CineonLog.code(density: model.negativePrintingDensity(model.layerLogExposure(exposed)))
            #expect(simd_reduce_max(abs(code - expected)) <= 1, "\(light): \(code), expected \(expected)")
        }
    }

    /// Kennel & Snider 1993: minimum density at code 95, and a normal negative's 18% gray at 470. The first is ours by
    /// definition; the second is a property of the film model, checked against a published number it wasn't fitted to.
    @Test func midGrayFallsWhereANormalCineonNegativeHasIt() throws {
        let codes = ParsedDPX(try Self.renderer.negativeDPX(Self.patches, .neutral)).codes
        print("MOV-183 codes: 18% \(codes[0]), 90% \(codes[1]), 2% \(codes[2]), black \(codes[3])")
        #expect(codes[3] == SIMD3(repeating: 95))
        #expect(simd_reduce_max(abs(codes[0] - 470)) <= 90, "within a stop of 470: \(codes[0])")
    }

    /// A long frame spans several strips; each row must land where it belongs.
    @Test func rowsStayInOrderAcrossStrips() throws {
        let height = 1100
        let ramp = Fixtures.image(width: 2, height: height, space: Self.linearP3) { x, y in
            let v = 0.02 * pow(2, 6 * Float(height - 1 - y) / Float(height - 1))
            return x == 0 ? SIMD3(v, v, v) : SIMD3(repeating: 0.18)
        }
        let file = ParsedDPX(try Self.renderer.negativeDPX(Negative(image: ramp, contract: .sceneReferred), .neutral))
        #expect(file.codes.count == 2 * height)
        let greens = stride(from: 0, to: file.codes.count, by: 2).map { file.codes[$0].y }
        let rising = zip(greens, greens.dropFirst()).allSatisfy { $0 <= $1 }
        #expect(rising, "darkest row first, as in the photo")
        #expect(greens[height - 1] - greens[0] > 400)
        let grays = Set(stride(from: 1, to: file.codes.count, by: 2).map { file.codes[$0].y })
        #expect(grays.count == 1)
    }

    // MARK: What goes where

    @Test func printerLightsAndScanToningAreInTheLUTOnly() throws {
        let printed = RegressionCase.adjust { ($0.warmth, $0.tint, $0.scanToning) = (0.5, 0.3, 0.6) }
        #expect(try Self.renderer.negativeDPX(Self.patches, printed) == Self.renderer.negativeDPX(Self.patches, .neutral))
        #expect(try Self.renderer.printLUT(printed) != Self.renderer.printLUT(.neutral))
    }

    @Test func exposureColorAndHalationAreInTheNegativeOnly() throws {
        let exposed = RegressionCase.adjust { ($0.exposure, $0.color, $0.halation) = (1, 0.5, 0.8) }
        #expect(try Self.renderer.negativeDPX(Self.patches, exposed) != Self.renderer.negativeDPX(Self.patches, .neutral))
        #expect(try Self.renderer.printLUT(exposed) == Self.renderer.printLUT(.neutral))
    }

    @Test func aFinishedPictureOrADigicamLookHasNoNegative() {
        for contract in [InputContract.displayReferred, .previewEstimate] {
            #expect(throws: EmulsionError.noNegativeToExport) {
                try Self.renderer.negativeDPX(Negative(image: Self.patches.image, contract: contract), .neutral)
            }
        }
        let digicam = RegressionCase.adjust { $0.process = .digicam }
        #expect(throws: EmulsionError.noNegativeToExport) { try Self.renderer.negativeDPX(Self.patches, digicam) }
        #expect(throws: EmulsionError.noNegativeToExport) { try Self.renderer.printLUT(digicam) }
    }

    // MARK: The LUT

    @Test func lutIsTheModelsPrintOfItsInputCodes() throws {
        let model = Adjustments.neutral.model
        let lut = try Self.printedByNeutralLUT.get()
        #expect(lut.size == 65 && lut.values.count == 65 * 65 * 65)
        for (r, g, b) in [(0, 0, 0), (30, 30, 30), (40, 28, 24), (24, 36, 30), (22, 26, 41), (45, 44, 43)] {
            let codes = SIMD3(Double(r), Double(g), Double(b)) / 64 * 1023
            let light = model.print(density: CineonLog.density(code: codes))
            // The gamut fit isn't mirrored here, so only colors it leaves alone count.
            guard light.min() > 0.02, light.max() < 0.9 else { continue }
            let expected = SIMD3((0..<3).map { Fixtures.encode(light[$0]) })
            let difference = ColorDifference.deltaE2000(displayP3: lut.value(r, g, b), expected)
            #expect(difference < 0.05)
        }
    }
    static let printedByNeutralLUT = Result { ParsedCube(try renderer.printLUT(.neutral)) }

    @Test func modelsSplitPrintIsItsDirectPrint() {
        let model = Adjustments.neutral.model
        for light in Self.light where (model.sensitivity * light).min() > FilmModel.layerExposureFloor {
            let split = model.print(density: model.negativePrintingDensity(model.layerLogExposure(light)))
            #expect(simd_reduce_max(abs(split - model.render(light))) < 1e-6, "\(light)")
        }
    }
}

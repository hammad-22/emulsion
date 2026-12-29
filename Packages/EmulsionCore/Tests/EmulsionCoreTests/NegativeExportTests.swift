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
        "paper": RegressionCase.adjust { ($0.printMaterial, $0.warmth, $0.scanToning) = (.paper, 0.3, 0.4) },
        "tungsten800": RegressionCase.adjust(CuratedLooks.tungsten800) { ($0.grain, $0.highlights, $0.shadows) = (0, 0, 0) },
    ]

    static let scenes: [String: @Sendable () throws -> CIImage] = [
        "wedge": { SceneFixtures.wedge().image }, "chart24": { SceneFixtures.chart24() },
        "primaries": { SceneFixtures.primaries() }, "skin": { SceneFixtures.skinLike() },
        "whiteLamp": { lamp(SIMD3(1, 1, 1)) }, "warmLamp": { lamp(SIMD3(1, 0.6, 0.3)) }, "redLamp": { lamp(SIMD3(1, 0.2, 0.1)) },
        "iphone": { try RealScene.iphone12ProRAW.image() }, "pixel": { try RealScene.pixel8ProDNG.image() },
    ]
    /// `color` light from 4 to 10 stops over mid-gray.
    static func lamp(_ color: SIMD3<Float>) -> CIImage {
        Fixtures.image(width: 25, height: 1, space: SceneFixtures.linearP3) { x, _ in color * (0.18 * pow(2, 4 + Float(x) / 4)) }
    }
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
        let light = Fixtures.encodedFloats(negative.image, space: SceneFixtures.linearP3)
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
        return differences
    }

    /// The limits docs/ENGINE.md states ("Negative and print apart"). Light outside the layers' gamut loses what the
    /// clamped exposure can't carry, so it gets a looser one, and so does light
    /// past code 1023.
    @Test(arguments: scenes.keys.sorted(), looks.keys.sorted())
    func negativeThroughTheLUTIsTheDirectPrint(scene: String, look: String) throws {
        let differences = try Self.differences(scene, look)
        for path in Path.allCases {
            guard let summary = differences[path].map(ColorDifference.Summary.init) else { continue }
            switch path {
            case .carried: #expect(summary.max <= 2, "\(summary)")
            case .outsideLayerGamut: #expect(summary.max <= 6, "\(summary)")
            // A warm lamp keeps its color where the direct print burns out to white.
            case .pastCineonRange: #expect(summary.max <= (scene == "warmLamp" ? 16 : 5), "\(summary)")
            }
        }
    }

    // MARK: The negative

    /// Linear P3 light, 4 × 3 from the top left: every pixel differs, so a flipped or swapped axis or channel shows.
    static let light: [SIMD3<Double>] = [
        [0.18, 0.18, 0.18], [0.9, 0.9, 0.9], [0.02, 0.02, 0.02], [0, 0, 0],
        [0.6, 0.08, 0.05], [0.07, 0.5, 0.1], [0.04, 0.07, 0.7], [0.5, 0.45, 0.05],
        [0.35, 0.22, 0.15], [0.05, 0.4, 0.45], [2.5, 1.2, 0.4], [30, 20, 9],
    ]
    static let lightWidth = 4
    static let patches = Negative(
        image: Fixtures.image(width: lightWidth, height: light.count / lightWidth, space: SceneFixtures.linearP3) { x, y in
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
        #expect(file.u32(852) == .max && file.u32(1284 + 36) == .max, "elements 2 and 8 are undefined")
        #expect(file.u32(820) == 0 && file.bytes[1931] == 0, "description and alignment are zero")
    }

    /// The color mixer edits the light the film sees, so the negative has it and the LUT doesn't.
    @Test func theColorMixerIsInTheNegative() throws {
        var edit = Adjustments.neutral
        edit.colorMixer[.orange] = .init(hue: 0.3, saturation: -0.4, luminance: 0.2)
        edit.colorMixer[.blue] = .init(hue: -0.4, saturation: 0.3, luminance: -0.6)
        let mixed = try Self.renderer.kernels.colorMixed(Self.patches.image, edit.colorMixer)
        let file = try Self.renderer.negativeDPX(Self.patches, edit)
        #expect(try file == Self.renderer.negativeDPX(Negative(image: mixed, contract: .sceneReferred), .neutral))
        #expect(try file != Self.renderer.negativeDPX(Self.patches, .neutral))
        #expect(try Self.renderer.printLUT(edit) == Self.renderer.printLUT(.neutral))
    }

    @Test func codesAreTheModelsPrintingDensityInCineonLog() throws {
        let adjustments = try #require(Self.looks["graded"])
        let edit = RegressionCase.adjust(adjustments) { $0.halation = 0 }
        let model = edit.model
        let codes = ParsedDPX(try Self.renderer.negativeDPX(Self.patches, edit)).codes
        #expect(codes.count == Self.light.count)
        for (light, code) in zip(Self.light, codes) {
            let exposed = FilmModel.saturated(light * pow(2, edit.exposure + edit.ratingStops), edit.printSaturation)
            let logExposure = model.exposure(model.layerLogExposure(exposed), within: CineonLog.maximumDensity)
            let expected = CineonLog.code(density: model.negativePrintingDensity(logExposure))
            #expect(simd_reduce_max(abs(code - expected)) <= 1, "\(light): \(code), expected \(expected)")
        }
    }

    /// Kennel & Snider 1993: minimum density at code 95, and a normal negative's 18% gray at 470. The first is ours by
    /// definition; the second is a property of the film model, checked against a published number it wasn't fitted to.
    @Test func midGrayFallsWhereANormalCineonNegativeHasIt() throws {
        let codes = ParsedDPX(try Self.renderer.negativeDPX(Self.patches, .neutral)).codes
        #expect(codes[3] == SIMD3(repeating: 95))
        #expect(simd_reduce_max(abs(codes[0] - 470)) <= 90, "within a stop of 470: \(codes[0])")
    }

    /// A long frame spans several strips; each row must land where it belongs.
    @Test func rowsStayInOrderAcrossStrips() throws {
        let height = 4200
        let ramp = Fixtures.image(width: 2, height: height, space: SceneFixtures.linearP3) { x, y in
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

    // MARK: Spatial effects

    /// The largest ΔE00 of the DPX through its LUT against the direct render, light past code 1023 aside.
    static func largestDifference(_ negative: Negative, _ edit: Adjustments) throws -> Double {
        let file = ParsedDPX(try renderer.negativeDPX(negative, edit))
        let lut = ParsedCube(try renderer.printLUT(edit))
        let direct = Fixtures.encodedFloats(try renderer.render(negative, edit), space: Renderer.outputSpace)
        let differences = file.codes.enumerated().filter { $0.element.max() < CineonLog.maximumCode }.map { index, codes in
            let source = (file.height - 1 - index / file.width) * file.width + index % file.width
            return ColorDifference.deltaE2000(displayP3: lut.apply(codes), direct[source])
        }
        return try #require(differences.max())
    }

    /// A lamp on the seam between two strips, on a photo whose extent doesn't start at the origin.
    @Test func halationAndLightLeakCrossTheStrips() throws {
        let height = 2600
        let image = Fixtures.image(width: 96, height: height, space: SceneFixtures.linearP3) { x, y in
            let fromTop = height - 1 - y
            let lamp = abs(x - 48) < 12 && abs(fromTop - 2048) < 12
            let wave = 1 + 0.5 * sin(Float(x + fromTop) / 40)
            return lamp ? SIMD3<Float>(6, 5, 4) : SIMD3<Float>(0.1, 0.12, 0.16) * wave
        }
        let negative = Negative(image: image.transformed(by: CGAffineTransform(translationX: 37, y: -19)), contract: .sceneReferred)
        let edit = RegressionCase.adjust { ($0.halation, $0.lightLeak, $0.lightLeakVariation) = (1, 0.6, 74) }
        let codes = try Self.renderer.negativeDPX(negative, edit)
        #expect(try codes != Self.renderer.negativeDPX(negative, RegressionCase.adjust(edit) { $0.halation = 0 }))
        #expect(try codes != Self.renderer.negativeDPX(negative, RegressionCase.adjust(edit) { $0.lightLeak = 0 }))
        let largest = try Self.largestDifference(negative, edit)
        #expect(largest <= 2)
    }

    @Test func measuredHighlightsReachTheNegative() throws {
        let (estimated, measured) = MeasuredCoreTests.negatives(HighlightTruthScenes.nightLamps())
        let edit = RegressionCase.adjust(CuratedLooks.nightGlow) { ($0.grain, $0.highlights, $0.shadows) = (0, 0, 0) }
        #expect(try Self.renderer.negativeDPX(measured, edit) != Self.renderer.negativeDPX(estimated, edit))
        let largest = try Self.largestDifference(measured, edit)
        #expect(largest <= 2)
    }

    // MARK: The LUT

    @Test func lutIsTheModelsPrintOfItsInputCodes() throws {
        let model = Adjustments.neutral.model
        let lut = try #require(try Self.luts.get()["neutral"])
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

    @Test func modelsSplitPrintIsItsDirectPrint() {
        let model = Adjustments.neutral.model
        for light in Self.light where (model.sensitivity * light).min() > FilmModel.layerExposureFloor {
            let split = model.print(density: model.negativePrintingDensity(model.layerLogExposure(light)))
            #expect(simd_reduce_max(abs(split - model.render(light))) < 1e-6, "\(light)")
        }
    }
}

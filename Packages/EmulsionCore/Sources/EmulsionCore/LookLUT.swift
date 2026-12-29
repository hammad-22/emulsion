import CoreGraphics
import Foundation
import simd

/// A display encoding a look LUT writes, full range.
package enum LookLUTOutput: String, CaseIterable, Sendable {
    case rec709, displayP3

    package var title: String {
        switch self {
        case .rec709: "Rec.709 Gamma 2.4"
        case .displayP3: "Display P3"
        }
    }

    package var contract: String {
        switch self {
        case .rec709: "Rec.709 primaries, D65, gamma 2.4 (BT.1886 with a zero black), full range"
        case .displayP3: "Display P3 primaries, D65, sRGB curve, full range"
        }
    }

    /// The space the print is read back in before `encode`.
    var renderSpace: CGColorSpace {
        switch self {
        case .rec709: Renderer.workingSpace
        case .displayP3: Renderer.outputSpace
        }
    }

    /// A value of `renderSpace` as this output's signal. Rec.709 holds less color than the print's Display P3: what
    /// falls outside is clipped per channel.
    func encode(_ value: SIMD4<Float>) -> SIMD4<Float> {
        let clipped = value.clamped(lowerBound: .zero, upperBound: .one)
        switch self {
        case .rec709: return SIMD4(pow(clipped.x, 1 / 2.4), pow(clipped.y, 1 / 2.4), pow(clipped.z, 1 / 2.4), 1)
        case .displayP3: return clipped
        }
    }
}

extension InputColorSpace {
    /// Encodings a look LUT can start from: scene light in a 0…1 signal. A display-referred source is printed relative
    /// to itself, and linear light has no headroom above 1 in a LUT.
    package static let lookLUTInputs = allCases.filter { $0.contract != .displayReferred && $0.transferCurve != .linear }
}

extension Adjustments {
    /// The effects that aren't a function of one pixel's color, so no LUT holds them.
    package static let spatialEffects: [(name: String, amount: WritableKeyPath<Adjustments, Double> & Sendable)] = [
        ("grain", \.grain), ("halation", \.halation), ("light leak", \.lightLeak), ("Highlights", \.highlights),
        ("Shadows", \.shadows),
    ]

    /// This edit without its spatial effects: what a LUT can hold.
    var pointwise: Adjustments {
        var a = self
        for effect in Self.spatialEffects { a[keyPath: effect.amount] = 0 }
        return a
    }
}

extension Renderer {
    /// `look` from `input`'s signal to `output`'s, spatial effects left out (docs/ENGINE.md, "Look packages"). The
    /// input is what the camera maker's formula takes (`InputColorSpace.formulaRange`). Film process only.
    package func lookLUT(
        _ look: Adjustments, title: String, from input: InputColorSpace, to output: LookLUTOutput, size: Int
    ) throws -> CubeLUT {
        guard look.process == .film, InputColorSpace.lookLUTInputs.contains(input) else { throw EmulsionError.noNegativeToExport }
        let negative = try developer.scene(fromEncoded: CubeLUT.inputs(size: size), as: input, range: input.formulaRange)
        // The cube's colors are no picture, so its own mean says nothing about the flare.
        let film = look.model.viewed(atFrameMean: FilmStock.Viewing.nominalFrameMean)
        let image = try renderFilm(negative, look.pointwise.clamped(), model: film)
        defer { context.clearCaches() }
        return CubeLUT(
            title: title,
            comments: [
                "Input: \(input.title), full range.",
                "Output: \(output.contract).",
                "Not included: \(Adjustments.spatialEffects.map(\.name).joined(separator: ", ")).",
            ],
            size: size,
            values: try context.floats(of: image, in: image.extent, colorSpace: output.renderSpace).map(output.encode))
    }
}

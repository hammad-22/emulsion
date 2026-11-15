import Foundation
import simd

/// The stock Emulsion prints with, plus the texture and control constants the renderer uses.
/// The color and tone system itself is `FilmModel`; its parameters come from a stock file.
public enum FilmLook {
    /// The default stock, `Resources/Stocks/emulsion-default.json`.
    public static let stock = bundledModel(named: "emulsion-default")
    /// The tungsten-balanced stock, `Resources/Stocks/tungsten-500.json` (`FilmStockChoice.tungsten`).
    static let tungstenStock = bundledModel(named: "tungsten-500")

    private static func bundledModel(named name: String) -> FilmModel {
        do throws(EmulsionError) {
            return try FilmModel(stock: .bundled(named: name))
        } catch {
            // Bundled stocks ship inside the engine and are tested, so failing here is a build mistake, not user input.
            fatalError("The bundled stock \(name) is unusable: \(error.developerDescription)")
        }
    }
    /// Width of the assumed frame: the full-aperture 35 mm camera gate, 0.980 in. The image's long
    /// edge maps to it (halation's spread, grain's pixel size). Other gauges are MOV-31.
    static let frameWidthMillimetres = 24.89
    /// Pixel side on the film in µm: the image's long edge spans the assumed frame width.
    static func micrometresPerPixel(longEdge: Double) -> Double { frameWidthMillimetres * 1000 / longEdge }
    /// Default grain amount, size and color, the owner's look pick of 14 Nov 2026 (docs/DECISIONS.md; artistic).
    static let grainAmount = 1.0, grainSize = 1.75, grainColor = 0.3
    /// The film grain control's top: twice the datasheet granularity (artistic headroom, owner 14 Nov 2026).
    static let maximumGrainAmount = 2.0
    /// Printer points per unit of the Warmth/Tint controls (log10 print exposure).
    public static let printerPoint = 0.05
    /// Saturation gain per unit of the Color control, above and below zero.
    public static let colorBoost = 0.5, colorCut = 0.8

    /// Display-referred sources (JPEG/HEIC): display white is estimated as a scene this many
    /// stops over mid-gray, and display black this many below. Engineering choices, not
    /// measurements: the film prints neither pure white nor pure black, so a finite estimate
    /// is picked that keeps edits smooth (see `FilmModel.SoftEnds`).
    static let displayCeilingStops = 4.0
    /// The scene estimate of display white (neutral), the clip level of display-referred inputs.
    static let displayWhiteScene = 0.18 * pow(2, displayCeilingStops)
    /// The deepest exposure at which the fitted negative's toe still gives the print a usable
    /// slope; chosen by the near-black banding sweep (docs/ENGINE.md), not measured.
    static let displayFloorStops = -6.0
    /// The scene-estimate bisection searches this far beyond the floor and ceiling.
    static let displaySearchMarginStops = 0.5
    /// Display-linear values between these knees pass to the neutral-response inversion
    /// unchanged; above and below, the soft ends bend them into the print's reachable range.
    /// Engineering choices, not measurements.
    static let displayShoulderKnee = 0.75
    static let displayToeKnee = 0.006
}

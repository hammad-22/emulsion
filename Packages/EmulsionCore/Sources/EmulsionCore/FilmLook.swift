import Foundation
import simd

/// The stock Emulsion prints with, plus the texture and control constants the renderer uses.
/// The color and tone system itself is `FilmModel`; its parameters come from a stock file.
public enum FilmLook {
    /// The default stock, `Resources/Stocks/emulsion-default.json`.
    public static let stock = bundledModel(named: "emulsion-default")
    /// The tungsten-balanced stock, `Resources/Stocks/tungsten-500.json` (`FilmStockChoice.tungsten`).
    static let tungstenStock = bundledModel(named: "tungsten-500")
    /// The two negatives printed on photo paper, `Resources/Papers/glossy-paper.json` (`PrintMaterial.paper`).
    static let stockOnPaper = bundledModel(named: "emulsion-default", paper: "glossy-paper")
    static let tungstenStockOnPaper = bundledModel(named: "tungsten-500", paper: "glossy-paper")

    private static func bundledModel(named name: String, paper: String? = nil) -> FilmModel {
        do throws(EmulsionError) {
            let stock = try FilmStock.bundled(named: name)
            guard let paper else { return try FilmModel(stock: stock) }
            return try FilmModel(stock: stock.printed(on: .bundled(named: paper)))
        } catch {
            // Bundled stocks ship inside the engine and are tested, so failing here is a build mistake, not user input.
            fatalError("The bundled stock \(name) is unusable: \(error.developerDescription)")
        }
    }
    /// Width of the assumed frame: a 35 mm still frame (36 × 24 mm), the format of the owner's film the halation is
    /// calibrated to. The image's long edge maps to it (halation's spread). Other gauges are MOV-31.
    static let frameWidthMillimetres = 36.0
    /// Default grain amount (the original grain's, before MOV-162; owner 15 Nov 2026): the in-app camera's grain, adjustable in the editor.
    static let grainAmount = 0.35
    /// Print grain cell size as a fraction of the long edge (≈1.7 px at 4032; artistic, as the original two-octave value-noise grain (before MOV-162)).
    static let printGrainCell = 1.0 / 2400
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
    /// The toe knee's least multiple of the print's black: above 1, or the toe folds back. Lifts the knee only for a
    /// paper, whose surface light raises its black; both bundled films' black is under half of `displayToeKnee`.
    static let displayToeKneeOverBlack = 2.0
}

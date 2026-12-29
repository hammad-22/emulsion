import EmulsionCore
import Foundation

extension LookPackage {
    var readme: String {
        """
        EMULSION LOOKS
        \(size)-point .cube LUTs: camera signal in, finished picture out.

        THESE LUTS ARE COLOR ONLY
        A LUT changes each pixel by its own color. Effects that depend on the pixels around it, or on where it sits in
        the frame, are NOT in these files:
          - grain
          - halation (the glow around bright light)
          - light leaks
          - Highlights and Shadows (local tone)
        So a look here won't fully match the same look in Emulsion. What each one leaves out:
        \(looks.map { "  - \($0.name): \(Self.leftOut(of: $0.adjustments))" }.joined(separator: "\n"))

        CHOOSING A FILE
        Folders are: display output / camera input / look.
        Pick the input that matches how the clip is encoded, not only the camera's brand. A LUT for another input gives
        wrong color and exposure.

        INPUTS (signal the LUT expects)
        \(inputs.map { "  - \($0.title): \(Self.inputNote($0))" }.joined(separator: "\n"))
        Values are full range, 0 to 1, as the camera maker's formula defines them. If blacks look lifted or crushed,
        check the clip's data levels (video or full) first.

        OUTPUTS
        \(LookLUTOutput.allCases.map { "  - \($0.title): \($0.contract)." }.joined(separator: "\n"))
        The looks are made for Display P3. The Rec.709 files show the same colors where Rec.709 can, and clip the
        more saturated ones, which can shift their hue.

        DAVINCI RESOLVE
        1. Project Settings > Color Management > Lookup Tables > Open LUT Folder.
        2. Copy this whole folder there.
        3. Click Update Lists.
        4. On the Color page, apply one LUT to a node that receives the input named by its folder.
        Camera inputs (all but the two below): don't convert the clip with color management or a Color Space Transform
        before the LUT.
        DaVinci Intermediate and ACEScct are grading spaces, not camera encodings. Convert the clip to that space first,
        with color management or a Color Space Transform, then apply the LUT. Use these for a camera not listed here.
        With any input, don't convert the picture to a display after the LUT: it already does that. Set the timeline output to match the LUT's output. Adjust exposure
        and balance in a node before the LUT. Use tetrahedral or trilinear interpolation.

        ACCURACY
        \(Self.accuracyNote(size: size))

        BASELIGHT
        We have no checked steps for Baselight. The files are plain .cube text (red changes fastest). Apply one where the
        image is in the encoding its folder names, and treat the result as the output named above.

        TESTED
        A 65-point package was checked in DaVinci Resolve Studio 21.0 and 21.2.2 on a Mac, with a synthetic color chart.
        At the LUT points we sampled, every LUT gave the values in its file to within 16-bit rounding. Between points it
        matched trilinear interpolation to within 0.1 dE2000. The Apple Log 2 LUTs were added later and haven't been
        checked there. We haven't tested camera footage, 33-point files, tetrahedral interpolation or Baselight.
        Check one shot before you rely on them.

        ABOUT THE LOOKS
        The looks are artistic. They aren't measured matches to any film stock.
        Emulsion develops a RAW photo with Cinema at 3200 K. A LUT can't: set the clip's white balance to 3200 K
        for the same rendering, where tungsten light is near neutral and daylight is blue.
        """ + "\n"
    }

    /// ΔE00 against the engine's own print, measured by `LookPackageTests` (docs/ENGINE.md, "Look packages").
    private static func accuracyNote(size: Int) -> String {
        size == 65
            ? "Ordinary colors are within about 1 dE2000 of Emulsion's own print. Very bright, saturated light (neon, LEDs) can be off by up to about 9."
            : "Ordinary colors are within about 2.5 dE2000 of Emulsion's own print. Very bright, saturated light (neon, LEDs) can be off by up to about 13. The 65-point package is closer."
    }

    static func leftOut(of look: Adjustments) -> String {
        let used = Adjustments.spatialEffects.filter { look[keyPath: $0.amount] != 0 }.map(\.name)
        return used.isEmpty ? "nothing" : used.joined(separator: ", ")
    }

    /// Where 18% gray sits, so a colorist can check the input with a gray card.
    static func inputNote(_ input: InputColorSpace) -> String {
        "18% gray at \(String(format: "%.3f", input.formulaInput(ofLight: 0.18)))"
    }
}

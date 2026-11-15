import Foundation

/// Descriptive artistic choices using the built-in processes, not measured matches to named film stocks or cameras.
public enum CuratedLooks {
    // Amounts are artistic defaults chosen to express each description, not fitted stock data.
    // Film grain amounts keep their ratio to the default grain, scaled ÷0.35 when it rose from 0.35 to 1 (owner, 14 Nov 2026).
    public static let recipes: [Recipe] = [
        make(
            "00000000-0000-0000-0000-000000000001", String(localized: "Everyday", bundle: .module),
            String(localized: "Balanced color with gentle texture.", bundle: .module)
        ) { _ in },
        make(
            "00000000-0000-0000-0000-000000000002", String(localized: "Warm Light", bundle: .module),
            String(localized: "Warm printer lights and soft, open shadows.", bundle: .module)
        ) {
            $0.warmth = 0.25
            $0.shadows = 0.2
            $0.highlights = 0.15
            $0.grain = 0.71
        },
        make(
            "00000000-0000-0000-0000-000000000003", String(localized: "Quiet Color", bundle: .module),
            String(localized: "Restrained color, cool light and fine texture.", bundle: .module)
        ) {
            $0.color = -0.3
            $0.warmth = -0.12
            $0.grain = 0.43
            $0.halation = 0.15
        },
        make(
            "00000000-0000-0000-0000-000000000004", String(localized: "Night Glow", bundle: .module),
            String(localized: "Rich color, lifted shadows and a stronger glow.", bundle: .module)
        ) {
            $0.color = 0.15
            $0.shadows = 0.3
            $0.highlights = 0.25
            $0.halation = 0.65
            $0.backing = .unbacked
            $0.grain = 1.29
        },
        make(
            "00000000-0000-0000-0000-000000000005", String(localized: "Digicam 2004", bundle: .module),
            String(localized: "Washed-out tones, blown highlights, color casts and crunchy in-camera processing.", bundle: .module)
        ) {
            $0.process = .digicam
            $0.grain = DigicamLook.defaultNoise
            $0.halation = DigicamLook.defaultProcessing
        },
        // Artistic, pending owner approval (MOV-148); see docs/ENGINE.md, "Night film".
        make(
            "00000000-0000-0000-0000-000000000006", String(localized: "Tungsten 800", bundle: .module),
            String(localized: "Tungsten-balanced night film: red halation, visible grain.", bundle: .module)
        ) {
            $0.stock = .tungsten
            $0.ratingStops = -2.0 / 3.0
            $0.backing = .unbacked
            $0.halation = 0.5
            $0.highlightEnergyStops = 5.25
            $0.scanToning = 1
        },
    ].compactMap { $0 }

    private static func make(_ id: String, _ name: String, _ summary: String, edit: (inout Adjustments) -> Void) -> Recipe? {
        var adjustments = Adjustments()
        edit(&adjustments)
        guard let id = UUID(uuidString: id) else { return nil }
        return try? Recipe(id: id, name: name, summary: summary, adjustments: adjustments)
    }
}

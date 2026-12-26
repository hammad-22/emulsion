import EmulsionCore
import EmulsionKit
import Foundation

/// The lab's copyable text readout (MOV-179): every engine parameter of an edit as `key: value unit`, one per line, in
/// groups. A value that differs from the reference (else the approved value) ends in `*` and the reference in
/// parentheses. The same in every locale. No personal data: no location, user name or file path; of the capture only
/// the device model and the camera settings.
public enum LabReadout {
    public static func text(
        edit: LabEdit, reference: LabEdit? = nil, look: String? = nil, capture: CaptureInfo? = nil, photoName: String? = nil,
        aspect: Double? = nil
    ) -> String {
        var lines = ["Emulsion lab readout"]
        if let photoName { lines.append("photo: \(URL(filePath: photoName).lastPathComponent)") }
        lines += section("Capture", capture.map(captureLines) ?? ["capture: unknown"])
        let a = edit.adjustments
        let compared = reference ?? LabEdit(adjustments: approvedAdjustments(for: a), tuning: .approved)
        let base = compared.adjustments
        func line(_ key: String, _ value: String, _ was: String) -> String {
            value == was ? "\(key): \(value)" : "\(key): \(value) * (\(reference == nil ? "approved" : "reference") \(was))"
        }
        func amount(_ key: String, _ path: KeyPath<Adjustments, Double>, signed: Bool) -> String {
            func shown(_ v: Double) -> String { LabControl.number(v * 100, fractionDigits: 0, signed: signed) }
            return line(key, shown(a[keyPath: path]), shown(base[keyPath: path]))
        }
        func stops(_ v: Double) -> String { LabControl.number(v, fractionDigits: 2, signed: true) + " stops" }

        // Only the bands moved here or in the reference: 24 zeros would hide the rest.
        let mixerLines = ColorMixer.Band.allCases.filter {
            a.colorMixer[$0] != .init() || base.colorMixer[$0] != .init()
        }.flatMap { band in
            [
                amount("mixer.\(band.rawValue).hue", \.colorMixer[band].hue, signed: true),
                amount("mixer.\(band.rawValue).saturation", \.colorMixer[band].saturation, signed: true),
                amount("mixer.\(band.rawValue).luminance", \.colorMixer[band].luminance, signed: true),
            ]
        }

        lines += section(
            "Look",
            [
                "look: \(look ?? "none")", line("process", a.process.rawValue, base.process.rawValue),
                line("stock", a.stock.rawValue, base.stock.rawValue), line("backing", a.backing.rawValue, base.backing.rawValue),
                line("print", a.printMaterial.rawValue, base.printMaterial.rawValue),
                line("rating", stops(a.ratingStops), stops(base.ratingStops)),
                "seed: \(LabControl.number(a.seed, fractionDigits: 0, signed: false))",
            ])
        lines += section(
            "Light",
            [
                line("exposure", stops(a.exposure), stops(base.exposure)), amount("highlights", \.highlights, signed: true),
                amount("shadows", \.shadows, signed: true),
            ])
        lines += section(
            "Color",
            [
                line("whiteBalance", whiteBalance(a), whiteBalance(base)), amount("warmth", \.warmth, signed: true),
                amount("tint", \.tint, signed: true), amount("color", \.color, signed: true),
                amount("scanToning", \.scanToning, signed: false),
            ] + mixerLines)
        if a.process != .film { lines.append("(digicam process: the lab tuning below isn't used)") }
        for group in LabControlGroup.allCases {
            var groupLines = group.allControls.map { control in
                let was = compared[keyPath: control.keyPath]
                return line(control.id, control.formatted(edit[keyPath: control.keyPath]), control.formatted(was))
            }
            switch group {
            case .grain:
                let offset = edit.tuning.grain.seedOffset
                let was = compared.tuning.grain.seedOffset
                groupLines.append(line("grain.seedOffset", "\(offset)", "\(was)"))
            case .lightLeak:
                if let aspect { groupLines.append("lightLeak.causes: " + edit.lightLeakCauses(aspect: aspect).joined(separator: ", ")) }
            case .halation: break
            }
            lines += section(group.title, groupLines)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The tuning parameters that differ from the approved ones, as `id=value`, for logs; empty at approved.
    public static func changedTuning(_ edit: LabEdit) -> [String] {
        let approved = LabEdit(adjustments: edit.adjustments, tuning: .approved)
        // Controls of the ordinary edit read the same adjustments in both, so only tuning differs.
        var changed = LabControlGroup.allCases.flatMap(\.allControls).filter { edit[keyPath: $0.keyPath] != approved[keyPath: $0.keyPath] }
            .map { "\($0.id)=\($0.formatted(edit[keyPath: $0.keyPath]))" }
        if edit.tuning.grain.seedOffset != 0 { changed.append("grain.seedOffset=\(edit.tuning.grain.seedOffset)") }
        return changed
    }

    /// Numbers the same in every locale.
    private static let posix = Locale(identifier: "en_US_POSIX")

    private static func section(_ title: String, _ lines: [String]) -> [String] { ["", "[\(title)]"] + lines }

    /// Where the editor's rulers rest (`restingEdit`), with the photo's own seed and white balance.
    private static func approvedAdjustments(for adjustments: Adjustments) -> Adjustments {
        var rest = adjustments.restingEdit
        (rest.seed, rest.whiteBalance) = (adjustments.seed, adjustments.whiteBalance)
        return rest
    }

    private static func whiteBalance(_ adjustments: Adjustments) -> String {
        guard let balance = adjustments.developWhiteBalance else { return "as shot" }
        let source = adjustments.whiteBalance == nil ? " (film balance)" : ""
        return LabControl.number(balance.temperature, fractionDigits: 0, signed: false) + " K, tint "
            + LabControl.number(balance.tint, fractionDigits: 0, signed: true) + source
    }

    private static func captureLines(_ info: CaptureInfo) -> [String] {
        func optional(_ value: Double?, digits: Int, unit: String = "") -> String {
            value.map { LabControl.number($0, fractionDigits: digits, signed: false) + unit } ?? "unknown"
        }
        var lines = [
            "device: \(info.deviceModel)", "format: \(info.format.rawValue)", "requestedResolution: \(info.requestedResolution.rawValue)",
            "rawSize: " + (info.rawPixelWidth.flatMap { w in info.rawPixelHeight.map { "\(w) × \($0) px" } } ?? "unknown"),
            "lens: \(info.lens.rawValue)",
            "exposureTime: " + (info.exposureSeconds.map { CaptureInfo.shutterSpeed($0, locale: posix) } ?? "unknown"),
            "iso: \(optional(info.iso, digits: 0))", "aperture: f/\(optional(info.aperture, digits: 1))",
            "focalLength: \(optional(info.focalLengthMillimetres, digits: 2, unit: " mm"))",
        ]
        if let flash = info.flashMode { lines.append("flash: \(flash.rawValue)") }
        if let fired = info.flashFired { lines.append("flashFired: \(fired)") }
        if let pair = info.pair {
            lines.append("pair: frame \(pair.index + 1) of \(pair.count), gap " + optional(pair.gapSeconds, digits: 3, unit: " s"))
        }
        return lines
    }
}

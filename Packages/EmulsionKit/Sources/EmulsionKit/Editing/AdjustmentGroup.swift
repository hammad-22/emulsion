import EmulsionCore
import Foundation

/// The editor's controls, grouped the way the film process is: exposure and local tone, the
/// RAW develop's white balance, printer lights and color density, then texture. Shared so iOS
/// and Mac show the same controls with the same ranges; the iPhone panel shows one group at a time.
/// The digicam process uses the same controls, two of them under its own names
/// (`AdjustmentControl.title(for:)`).
public enum AdjustmentGroup: String, CaseIterable, Identifiable, Sendable {
    case light, whiteBalance, color, texture

    public var id: Self { self }

    /// The ranges `Adjustments.clamped()` enforces before rendering.
    static let exposureRange = Adjustments.exposureRange
    static let balanceRange = Adjustments.balanceRange
    static let amountRange = Adjustments.amountRange
    /// One ruler tick of white balance tint, in Apple's units (−150…150).
    static let whiteBalanceTintIncrement = 2.0

    /// The groups a photo has: white balance only for a RAW photo, once its as-shot white
    /// balance is known.
    public static func available(whiteBalanceAsShot asShot: CameraWhiteBalance?) -> [AdjustmentGroup] {
        allCases.filter { $0 != .whiteBalance || asShot != nil }
    }

    public var title: String {
        switch self {
        case .light: String(localized: "Light", bundle: .module)
        case .whiteBalance: String(localized: "White Balance", bundle: .module)
        case .color: String(localized: "Color", bundle: .module)
        case .texture: String(localized: "Texture", bundle: .module)
        }
    }

    /// Whether the paper print switch (`Adjustments.printMaterial`) shows with the group: Color holds the printer lights and
    /// the print's color. The digicam process makes no print.
    public func offersPaperPrint(process: RenderProcess) -> Bool { self == .color && process == .film }

    /// The one control whose value differs between two edits, or nil when none or several
    /// do (Reset Edits): a ruler move changes exactly one.
    public static func changedControl(
        from old: Adjustments, to new: Adjustments, whiteBalanceAsShot asShot: CameraWhiteBalance?
    ) -> (group: AdjustmentGroup, control: AdjustmentControl.ID)? {
        let changed = allCases.flatMap { group in
            group.controls(whiteBalanceAsShot: asShot, process: new.process)
                .filter { old[keyPath: $0.keyPath] != new[keyPath: $0.keyPath] }.map { (group: group, control: $0.id) }
        }
        return changed.count == 1 ? changed[0] : nil
    }

    /// The group's controls in `process`. White balance has none without the photo's as-shot white balance; the light
    /// leak is film only.
    public func controls(whiteBalanceAsShot asShot: CameraWhiteBalance?, process: RenderProcess = .film) -> [AdjustmentControl] {
        switch self {
        case .whiteBalance:
            guard let asShot = asShot?.clamped() else { return [] }
            return [
                .init(
                    title: String(localized: "Temperature", bundle: .module), keyPath: \.[temperatureAsShot: asShot],
                    range: TemperatureScale.range, unit: .temperature),
                .init(
                    title: String(localized: "Tint", bundle: .module, comment: "White balance tint, green to magenta"),
                    accessibilityLabel: String(localized: "White Balance Tint", bundle: .module),
                    keyPath: \.[tintAsShot: asShot], range: CameraWhiteBalance.tintRange, unit: .whiteBalanceTint),
            ]
        case .light:
            return [
                .init(title: String(localized: "Exposure", bundle: .module), keyPath: \.exposure, range: Self.exposureRange, unit: .stops),
                .init(title: String(localized: "Highlights", bundle: .module), keyPath: \.highlights, range: Self.balanceRange),
                .init(title: String(localized: "Shadows", bundle: .module), keyPath: \.shadows, range: Self.balanceRange),
            ]
        case .color:
            return [
                .init(title: String(localized: "Warmth", bundle: .module), keyPath: \.warmth, range: Self.balanceRange),
                .init(title: String(localized: "Tint", bundle: .module), keyPath: \.tint, range: Self.balanceRange),
                .init(title: String(localized: "Color", bundle: .module), keyPath: \.color, range: Self.balanceRange),
            ]
        case .texture:
            let lightLeak = AdjustmentControl(
                title: String(localized: "Light Leak", bundle: .module), keyPath: \.lightLeak, range: Self.amountRange,
                shuffleAccessibilityLabel: String(localized: "Shuffle Light Leak", bundle: .module))
            return [
                .init(
                    title: String(localized: "Grain", bundle: .module), digicamTitle: String(localized: "Noise", bundle: .module),
                    keyPath: \.grain, range: Self.amountRange),
                .init(
                    title: String(localized: "Halation", bundle: .module), digicamTitle: String(localized: "Processing", bundle: .module),
                    keyPath: \.halation, range: Self.amountRange, offersBacking: process == .film),
            ] + (process == .film ? [lightLeak] : [])
        }
    }
}

extension Adjustments {
    /// Where the editor's controls rest for this edit: the defaults for its process, on its stock.
    package var restingEdit: Adjustments {
        var rest = Adjustments.defaults(for: process)
        rest.stock = stock
        return rest
    }
}

/// One adjustment: its editable value, range and display units.
public struct AdjustmentControl: Identifiable {
    enum Unit { case stops, amount, temperature, whiteBalanceTint }

    /// The film process's title, and VoiceOver's label: the title, unless another group has a
    /// control of the same title.
    private let filmTitle: String
    private let filmAccessibilityLabel: String
    /// The title in the digicam process when it differs (Grain is sensor noise, Halation the
    /// in-camera processing: fringing, lens, sharpening and JPEG).
    private let digicamTitle: String?
    public let keyPath: WritableKeyPath<Adjustments, Double>
    public let range: ClosedRange<Double>
    let unit: Unit
    /// VoiceOver's name for the control's Shuffle, which picks another variation of what it adds (the light leak's);
    /// nil when it has none.
    public let shuffleAccessibilityLabel: String?
    /// Whether the film backing (`Adjustments.hasAntihalationBacking`) is chosen beside the control: it decides how much the control does.
    public let offersBacking: Bool

    /// Unique across groups, which the title isn't (both tints are titled "Tint"), and the same in
    /// every process, so a selection survives switching process.
    public var id: String { filmAccessibilityLabel }

    /// The control's resting value in `adjustments`, where its ruler centres and Reset returns it: the
    /// default edit's value on the same stock, so the white balance rests at the stock's film balance
    /// (3200 K on the tungsten stock) and otherwise as shot.
    public func neutral(in adjustments: Adjustments) -> Double { adjustments.restingEdit[keyPath: keyPath] }

    init(
        title: String, accessibilityLabel: String? = nil, digicamTitle: String? = nil, keyPath: WritableKeyPath<Adjustments, Double>,
        range: ClosedRange<Double>, unit: Unit = .amount, shuffleAccessibilityLabel: String? = nil, offersBacking: Bool = false
    ) {
        self.filmTitle = title
        self.filmAccessibilityLabel = accessibilityLabel ?? title
        self.digicamTitle = digicamTitle
        self.keyPath = keyPath
        self.range = range
        self.unit = unit
        self.shuffleAccessibilityLabel = shuffleAccessibilityLabel
        self.offersBacking = offersBacking
    }

    /// Whether Shuffle would change the picture: the control has one and is away from its resting value.
    public func canShuffle(_ adjustments: Adjustments) -> Bool {
        shuffleAccessibilityLabel != nil && adjustments[keyPath: keyPath] != neutral(in: adjustments)
    }

    /// `adjustments` with another variation of what the control adds.
    public func shuffled(_ adjustments: Adjustments) -> Adjustments {
        guard shuffleAccessibilityLabel != nil else { return adjustments }
        var shuffled = adjustments
        shuffled.shuffleLightLeak()
        return shuffled
    }

    /// What the control is called in `process`.
    public func title(for process: RenderProcess) -> String {
        switch process {
        case .film: filmTitle
        case .digicam: digicamTitle ?? filmTitle
        }
    }

    /// What VoiceOver calls the control in `process`.
    public func accessibilityLabel(for process: RenderProcess) -> String {
        switch process {
        case .film: filmAccessibilityLabel
        case .digicam: digicamTitle ?? filmAccessibilityLabel
        }
    }

    /// A visible ruler tick and an accessible adjustment step.
    public var increment: Double {
        switch unit {
        case .stops: 0.1
        case .amount: 0.01
        case .temperature: TemperatureScale.increment
        case .whiteBalanceTint: AdjustmentGroup.whiteBalanceTintIncrement
        }
    }

    private static let signedInteger = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        .sign(strategy: .always(includingZero: false))

    /// Kelvin readouts are rounded to this: finer digits would suggest a precision the as-shot
    /// estimate doesn't have.
    private static let kelvinRounding = 10.0

    /// The value as VoiceOver speaks it: the readout, with a temperature's unit spelled out.
    public func accessibilityValue(_ value: Double) -> String {
        guard unit == .temperature else { return formatted(value) }
        return String(localized: "\(roundedKelvin(value)) kelvin", bundle: .module, comment: "Spoken colour temperature, e.g. 5,600 kelvin")
    }

    private func roundedKelvin(_ rulerValue: Double) -> String {
        ((TemperatureScale.kelvin(rulerValue: rulerValue) / Self.kelvinRounding).rounded() * Self.kelvinRounding)
            .formatted(.number.precision(.fractionLength(0)))
    }

    /// The value with a sign, e.g. "+0.7 EV" or "-35"; a temperature in kelvin, e.g. "5,600 K".
    public func formatted(_ value: Double) -> String {
        switch unit {
        case .temperature:
            return String(localized: "\(roundedKelvin(value)) K", bundle: .module, comment: "Colour temperature in kelvin, e.g. 5,600 K")
        case .whiteBalanceTint: return value.formatted(Self.signedInteger)
        case .stops:
            let stops = value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
            return String(localized: "\(stops) EV", bundle: .module, comment: "Exposure in stops, e.g. +0.7 EV")
        case .amount: return (value * 100).formatted(Self.signedInteger)
        }
    }
}

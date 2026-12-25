/// Hue, saturation and luminance per color band, applied to scene light before the film (docs/ENGINE.md, "Color mixer").
public struct ColorMixer: Hashable, Sendable {
    /// The bands around the hue circle, in hue order. Raw values are stored in edits and recipes; never rename one.
    public enum Band: String, CaseIterable, Sendable {
        case red, orange, yellow, green, aqua, blue, purple, magenta

        /// OKLab hue of the band's center, in degrees; artistic, placed so the orange band sits on skin
        /// (docs/CONSTANTS.md, "ColorMixer").
        var centerDegrees: Double {
            switch self {
            case .red: 25
            case .orange: 50
            case .yellow: 105
            case .green: 142
            case .aqua: 195
            case .blue: 255
            case .purple: 300
            case .magenta: 340
            }
        }
    }

    /// One band's settings, each −1…1 with 0 neutral.
    public struct BandSettings: Codable, Hashable, Sendable {
        /// Toward the next band (1) or the previous one (−1) in `Band` order.
        public var hue: Double
        /// From gray (−1) to the most saturated (1).
        public var saturation: Double
        /// Darker (−1) or brighter (1).
        public var luminance: Double

        public init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
            (self.hue, self.saturation, self.luminance) = (hue, saturation, luminance)
        }

        func clamped() -> BandSettings {
            let range = Adjustments.balanceRange
            return BandSettings(
                hue: hue.clamped(to: range), saturation: saturation.clamped(to: range), luminance: luminance.clamped(to: range))
        }
    }

    /// The bands moved from neutral; neutral bands are left out, so equal mixers compare equal.
    private var edited: [Band: BandSettings] = [:]

    public init() {}

    public subscript(band: Band) -> BandSettings {
        get { edited[band] ?? BandSettings() }
        set { edited[band] = newValue == BandSettings() ? nil : newValue }
    }

    public var isNeutral: Bool { edited.isEmpty }

    func clamped() -> ColorMixer {
        var mixer = self
        for band in Band.allCases { mixer[band] = self[band].clamped() }
        return mixer
    }
}

/// Stored as an object of the edited bands by name; a missing band is neutral.
extension ColorMixer: Codable {
    private struct BandKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ band: Band) { stringValue = band.rawValue }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let bands = try decoder.container(keyedBy: BandKey.self)
        for band in Band.allCases {
            self[band] = try bands.decodeIfPresent(BandSettings.self, forKey: BandKey(band)) ?? BandSettings()
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var bands = encoder.container(keyedBy: BandKey.self)
        for (band, settings) in edited { try bands.encode(settings, forKey: BandKey(band)) }
    }
}

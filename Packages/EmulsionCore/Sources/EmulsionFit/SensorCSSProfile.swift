import Foundation

/// Versioned camera spectral sensitivity (CSS) profile output by `emulsion-fit sensor` (MOV-207).
struct SensorCSSProfile: Codable, Sendable, Equatable {
    static let supportedFormatVersion = 1

    enum Method: String, Codable, Sendable, Equatable {
        case diffractionGrating = "diffraction-grating"
        case dngColorMatrix = "dng-color-matrix"
    }

    let formatVersion: Int
    let cameraModel: String
    let method: Method
    let wavelengthsNanometers: [Double]
    let red: [Double]
    let green: [Double]
    let blue: [Double]
    /// Relative L2 spectral error when ground truth is known (nil for real unmeasured captures).
    let relativeSpectralError: Double?
    /// Per-channel (R, G, B) RMS misfit to the `ColorMatrix` tags; for the grating, as a share of their overall signal.
    /// A small misfit doesn't prove the curves are right.
    let channelRMSResiduals: [Double]
    /// SHA-256 hex digest of the input measurements or camera matrices.
    let inputSHA256: String
    let provenance: String

    init(
        cameraModel: String,
        method: Method,
        wavelengthsNanometers: [Double],
        red: [Double],
        green: [Double],
        blue: [Double],
        relativeSpectralError: Double? = nil,
        channelRMSResiduals: [Double],
        inputSHA256: String,
        provenance: String
    ) {
        self.formatVersion = Self.supportedFormatVersion
        self.cameraModel = cameraModel
        self.method = method
        self.wavelengthsNanometers = wavelengthsNanometers
        self.red = red
        self.green = green
        self.blue = blue
        self.relativeSpectralError = relativeSpectralError
        self.channelRMSResiduals = channelRMSResiduals
        self.inputSHA256 = inputSHA256
        self.provenance = provenance
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        guard formatVersion == Self.supportedFormatVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .formatVersion, in: container,
                debugDescription: "Unsupported SensorCSSProfile formatVersion \(formatVersion); expected \(Self.supportedFormatVersion)."
            )
        }
        let cameraModel = try container.decode(String.self, forKey: .cameraModel)
        let method = try container.decode(Method.self, forKey: .method)
        let wavelengths = try container.decode([Double].self, forKey: .wavelengthsNanometers)
        let red = try container.decode([Double].self, forKey: .red)
        let green = try container.decode([Double].self, forKey: .green)
        let blue = try container.decode([Double].self, forKey: .blue)
        let relativeSpectralError = try container.decodeIfPresent(Double.self, forKey: .relativeSpectralError)
        let channelRMSResiduals = try container.decode([Double].self, forKey: .channelRMSResiduals)
        let inputSHA256 = try container.decode(String.self, forKey: .inputSHA256)
        let provenance = try container.decode(String.self, forKey: .provenance)

        guard !wavelengths.isEmpty,
            red.count == wavelengths.count,
            green.count == wavelengths.count,
            blue.count == wavelengths.count
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .wavelengthsNanometers, in: container,
                debugDescription: "Spectral channel lengths must be non-empty and match wavelengthsNanometers."
            )
        }
        guard channelRMSResiduals.count == 3 else {
            throw DecodingError.dataCorruptedError(
                forKey: .channelRMSResiduals, in: container,
                debugDescription: "channelRMSResiduals must have exactly 3 entries (R, G, B)."
            )
        }
        guard wavelengths.allSatisfy(\.isFinite),
            red.allSatisfy(\.isFinite),
            green.allSatisfy(\.isFinite),
            blue.allSatisfy(\.isFinite),
            channelRMSResiduals.allSatisfy(\.isFinite),
            relativeSpectralError.map(\.isFinite) ?? true
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .wavelengthsNanometers, in: container,
                debugDescription: "All numeric values in SensorCSSProfile must be finite."
            )
        }

        self.formatVersion = formatVersion
        self.cameraModel = cameraModel
        self.method = method
        self.wavelengthsNanometers = wavelengths
        self.red = red
        self.green = green
        self.blue = blue
        self.relativeSpectralError = relativeSpectralError
        self.channelRMSResiduals = channelRMSResiduals
        self.inputSHA256 = inputSHA256
        self.provenance = provenance
    }
}

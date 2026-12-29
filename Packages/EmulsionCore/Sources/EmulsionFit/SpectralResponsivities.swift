import Foundation

/// Π_c(λ) of one density definition; integral density per ST 2065-2:2020 Eq. 1.
struct SpectralResponsivities: Sendable, Equatable {
    enum Channel: String, CaseIterable, Codable, Sendable { case red, green, blue }

    /// 360–800 nm at the dye charts' 5 nm: spans every table read.
    static let grid = Array(stride(from: 360.0, through: 800, by: 5))

    let name: String
    let wavelengths: [Double]
    let channels: [[Double]]

    /// Each channel's mean wavelength, nm.
    var centroids: [Double] { channels.map { $0.dot(wavelengths) / $0.reduce(0, +) } }

    static func transmittance(_ spectralDensity: [Double]) -> [Double] { spectralDensity.map { pow(10, -$0) } }

    func densities(of spectralDensity: [Double]) -> [Double] {
        let transmittance = Self.transmittance(spectralDensity)
        return channels.map { weights in -log10(weights.dot(transmittance) / weights.reduce(0, +)) }
    }
}

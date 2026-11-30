import EmulsionKit
import SwiftUI

enum ExposureControl: CaseIterable, Identifiable {
    case shutter, iso, aperture

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .shutter: "Shutter Speed"
        case .iso: "ISO"
        case .aperture: "Aperture"
        }
    }

    var shortTitle: LocalizedStringKey { self == .shutter ? "Shutter" : title }

    func stops(in exposure: CameraExposure) -> [Double] {
        switch self {
        case .shutter: Array(exposure.shutterStops.reversed())
        case .iso: exposure.isoStops.map(Double.init)
        case .aperture: exposure.apertureStops.map(Double.init)
        }
    }

    func value(in exposure: CameraExposure) -> Double {
        switch self {
        case .shutter: exposure.shutterSeconds
        case .iso: Double(exposure.iso)
        case .aperture: Double(exposure.aperture)
        }
    }

    func nearestStopIndex(in exposure: CameraExposure, stops: [Double]) -> Int? {
        let reading = value(in: exposure)
        return stops.indices.min { abs(stops[$0] - reading) < abs(stops[$1] - reading) }
    }

    func change(to value: Double) -> CameraExposure.Change {
        switch self {
        case .shutter: .shutter(seconds: value)
        case .iso: .iso(Float(value))
        case .aperture: .aperture(Float(value))
        }
    }

    func readout(in exposure: CameraExposure) -> Text {
        if exposure.isManual || self == .aperture && exposure.apertureStops.isEmpty {
            return Text(formatted(value(in: exposure)))
        }
        return Text("Auto")
    }

    func formatted(_ value: Double) -> String {
        guard value > 0, value.isFinite else { return "—" }
        switch self {
        case .shutter where value < 1:
            return "1/\((1 / value).formatted(.number.grouping(.never).precision(.fractionLength(0))))"
        case .shutter:
            return String(localized: "\(value.formatted(.number.precision(.fractionLength(0...1)))) s")
        case .iso:
            return value.formatted(.number.grouping(.never).precision(.fractionLength(0)))
        case .aperture:
            return "ƒ/\(value.formatted(.number.precision(.fractionLength(1...2))))"
        }
    }
}

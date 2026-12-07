import EmulsionCore

/// The RAW white balance as two ruler values that rest at the white balance the photo develops at
/// while the user has set none: the stock's film balance (`filmWhiteBalance`, 3200 K on the tungsten
/// stock), else the photo's as-shot white balance. Subscripts, so a key path can carry the as-shot
/// value (`AdjustmentGroup.controls`).
extension Adjustments {
    /// Each ruler's value within this of the resting white balance counts as resting: a tenth of a
    /// ruler tick, far below a visible change, and above the rounding of a kelvin ↔ mired round trip.
    static let restingTolerance = (temperature: TemperatureScale.increment / 10, tint: AdjustmentGroup.whiteBalanceTintIncrement / 10)

    /// Temperature on the ruler's scale (`TemperatureScale`).
    subscript(temperatureAsShot asShot: CameraWhiteBalance) -> Double {
        get { TemperatureScale.rulerValue(kelvin: shownWhiteBalance(asShot: asShot).temperature) }
        set {
            setWhiteBalance(
                temperature: TemperatureScale.kelvin(rulerValue: newValue), tint: shownWhiteBalance(asShot: asShot).tint, asShot: asShot)
        }
    }

    /// Tint in Apple's units: positive renders magenta, negative green.
    subscript(tintAsShot asShot: CameraWhiteBalance) -> Double {
        get { shownWhiteBalance(asShot: asShot).tint }
        set { setWhiteBalance(temperature: shownWhiteBalance(asShot: asShot).temperature, tint: newValue, asShot: asShot) }
    }

    /// The white balance a RAW photo develops at (`developWhiteBalance`), as shot when that is nil.
    private func shownWhiteBalance(asShot: CameraWhiteBalance) -> CameraWhiteBalance { developWhiteBalance ?? asShot }

    /// Back at the resting values the white balance is nil again, so the photo doesn't count as
    /// edited and develops at the film balance, or exactly as shot.
    private mutating func setWhiteBalance(temperature: Double, tint: Double, asShot: CameraWhiteBalance) {
        let rest = filmWhiteBalance ?? asShot
        let temperatureOffset = TemperatureScale.rulerValue(kelvin: temperature) - TemperatureScale.rulerValue(kelvin: rest.temperature)
        let isResting = abs(temperatureOffset) <= Self.restingTolerance.temperature && abs(tint - rest.tint) <= Self.restingTolerance.tint
        whiteBalance = isResting ? nil : CameraWhiteBalance(temperature: temperature, tint: tint)
    }
}

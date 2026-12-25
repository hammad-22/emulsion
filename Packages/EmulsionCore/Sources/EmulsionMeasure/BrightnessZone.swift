/// The three brightness zones, by luma in display codes.
enum BrightnessZone: String, CaseIterable {
    case shadows, midtones, highlights

    init(luma: Double) {
        self = luma < 64 ? .shadows : luma < 192 ? .midtones : .highlights
    }
}

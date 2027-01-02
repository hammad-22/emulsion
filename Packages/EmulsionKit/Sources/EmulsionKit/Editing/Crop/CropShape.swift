import CoreGraphics

/// The shapes a crop can be held to. A shape lies on its side for a landscape crop.
public enum CropShape: String, CaseIterable, Identifiable, Sendable {
    case original, free, square, fourByFive, threeByFour, fiveBySeven, twoByThree, nineBySixteen

    public var id: Self { self }

    public var title: String {
        switch self {
        case .original: "Original"
        case .free: "Free"
        case .square: "Square"
        case .fourByFive: "4:5"
        case .threeByFour: "3:4"
        case .fiveBySeven: "5:7"
        case .twoByThree: "2:3"
        case .nineBySixteen: "9:16"
        }
    }

    public var accessibilityLabel: String { title.replacing(":", with: " by ") }

    /// The short side over the long one; nil for a shape the photo or a finger decides.
    private var ratio: Double? {
        switch self {
        case .original, .free: nil
        case .square: 1
        case .fourByFive: 4.0 / 5
        case .threeByFour: 3.0 / 4
        case .fiveBySeven: 5.0 / 7
        case .twoByThree: 2.0 / 3
        case .nineBySixteen: 9.0 / 16
        }
    }

    /// Width over height; nil when free.
    func aspect(of photo: CGSize, isPortrait: Bool) -> Double? {
        self == .original ? photo.width / photo.height : ratio.map { isPortrait ? $0 : 1 / $0 }
    }

    /// The shape a crop of `size` has; free when it has none of the others.
    static func matching(_ size: CGSize, of photo: CGSize) -> CropShape {
        let aspect = size.width / size.height
        return allCases.first {
            guard let own = $0.aspect(of: photo, isPortrait: size.height > size.width) else { return false }
            return abs(own / aspect - 1) < tolerance
        } ?? .free
    }

    /// Wider than the rounding of a small photo's crop, narrower than the 4% between 3:4 and 5:7.
    private static let tolerance = 0.005
}

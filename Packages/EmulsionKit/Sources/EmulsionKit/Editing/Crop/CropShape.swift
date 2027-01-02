import CoreGraphics

/// The shapes a crop can be held to. A shape lies on its side for a landscape crop.
public enum CropShape: String, CaseIterable, Identifiable, Sendable {
    case original, free, square, fourByFive, threeByFour, fiveBySeven, twoByThree, nineBySixteen

    public var id: Self { self }

    public var title: String {
        switch self {
        case .original: String(localized: "Original", bundle: .module, comment: "Crop shape")
        case .free: String(localized: "Free", bundle: .module, comment: "Crop shape")
        case .square: String(localized: "Square", bundle: .module, comment: "Crop shape")
        case .fourByFive: "4:5"
        case .threeByFour: "3:4"
        case .fiveBySeven: "5:7"
        case .twoByThree: "2:3"
        case .nineBySixteen: "9:16"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .original, .free, .square: title
        case .fourByFive: String(localized: "4 by 5", bundle: .module, comment: "Crop shape")
        case .threeByFour: String(localized: "3 by 4", bundle: .module, comment: "Crop shape")
        case .fiveBySeven: String(localized: "5 by 7", bundle: .module, comment: "Crop shape")
        case .twoByThree: String(localized: "2 by 3", bundle: .module, comment: "Crop shape")
        case .nineBySixteen: String(localized: "9 by 16", bundle: .module, comment: "Crop shape")
        }
    }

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
        let ratio = self == .original ? min(photo.width, photo.height) / max(photo.width, photo.height) : ratio
        return ratio.map { isPortrait ? $0 : 1 / $0 }
    }

    /// The shape a crop of `size` has; free when it has none of the others. A photo's own shape on its other side is
    /// Original only when the list has no name for it.
    static func matching(_ size: CGSize, of photo: CGSize) -> CropShape {
        let isPortrait = size.height > size.width
        func matches(_ shape: CropShape) -> Bool {
            guard let own = shape.aspect(of: photo, isPortrait: isPortrait) else { return false }
            return abs(own * size.height / size.width - 1) < tolerance
        }
        let isTurned = isPortrait != (photo.height > photo.width)
        if !isTurned, matches(.original) { return .original }
        return allCases.first { $0 != .original && matches($0) } ?? (matches(.original) ? .original : .free)
    }

    /// Wider than the rounding of a small photo's crop, narrower than the 5% between 3:4 and 5:7.
    private static let tolerance = 0.005
}

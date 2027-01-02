import CoreGraphics
import EmulsionCore
import Foundation

/// The crop screen's working copy of a photo's framing: what each control and gesture does to it. Nothing reaches the
/// photo's edit until `result` is stored, so Done is one edit and Cancel none.
/// Sizes and distances are pixels of the turned photo, along the crop's own sides.
public struct CropDraft: Equatable, Sendable {
    /// Its crop is the one asked for; `shown` is that crop fitted onto the photo.
    private var framing: Framing
    public private(set) var shape: CropShape
    /// The upright photo's size.
    public let photo: CGSize
    private let process: RenderProcess
    /// The framing as it was stored, and as the draft began.
    private let stored: Framing
    private let initial: Framing

    /// `process` decides what the photo shows without a crop.
    public init(_ framing: Framing, photo: CGSize, process: RenderProcess = .film) {
        var initial = framing.clamped()
        if framing.crop == nil { initial.crop = Self.uncropped(initial, photo: photo, process: process) }
        self.framing = initial
        self.photo = photo
        self.process = process
        self.initial = initial
        stored = framing
        shape = .original
        shape = .matching(pixels(crop), of: turnedPhoto)
    }

    /// The framing to store: the stored one while nothing has changed, so Done is no edit then. Without a crop when the
    /// whole photo is asked for, as an untouched photo has none.
    public var result: Framing {
        if Self.isClose(framing, initial) { return stored }
        var result = framing
        // A stored crop that is some look's own frame is kept: without it another look would show its frame instead.
        let frames = RenderProcess.allCases.map { Self.uncropped(initial, photo: photo, process: $0) }
        if stored.crop != nil, frames.contains(where: { Self.isClose(initial.crop, $0) }) { return result }
        // Without a crop the digicam straightens inside its own frame, not the photo, so a straightened one needs its crop.
        if isUncropped, process != .digicam || framing.straightenDegrees == 0 { result.crop = nil }
        return result
    }

    public var canReset: Bool { result != Framing() }

    public mutating func reset() { self = CropDraft(Framing(), photo: photo, process: process) }

    // MARK: What is on screen

    public var isFlipped: Bool { framing.isFlipped }
    public var quarterTurns: Int { framing.quarterTurns }
    public var turnedPhoto: CGSize { framing.turnedSize(of: photo) }

    /// The crop on the photo, as it will render.
    public var shown: (center: CGPoint, size: CGSize) {
        let shown = framing.shownCrop(of: photo)
        return (CGPoint(x: shown.centerX * turnedPhoto.width, y: shown.centerY * turnedPhoto.height), pixels(shown))
    }

    /// A distance along the crop's sides, as one on the photo behind it, which straightening turned clockwise.
    func onPhoto(_ distance: CGSize) -> CGSize { distance.applying(CGAffineTransform(rotationAngle: -angle)) }

    /// A distance on the photo, as one along the crop's sides.
    public func onScreen(_ distance: CGSize) -> CGSize { distance.applying(CGAffineTransform(rotationAngle: angle)) }

    private var angle: Double { framing.straightenDegrees * .pi / 180 }

    // MARK: Controls

    public var straightenDegrees: Double {
        get { framing.straightenDegrees }
        set {
            framing.straightenDegrees = newValue
            framing = framing.clamped()
        }
    }

    public mutating func turnClockwise() { framing.turnClockwise() }
    public mutating func flip() { framing.flip() }

    /// The largest crop of `shape`, in the middle of the photo; standing if the crop stands, and Original as the photo
    /// does. Free keeps the crop.
    public mutating func choose(_ shape: CropShape) {
        let size = pixels(crop)
        let followsPhoto = self.shape == .square || shape == .original
        let isPortrait = followsPhoto ? turnedPhoto.height > turnedPhoto.width : size.height > size.width
        self.shape = shape
        guard let aspect = shape.aspect(of: turnedPhoto, isPortrait: isPortrait) else { return }
        setLargest(aspect: aspect)
    }

    public var canTurnShape: Bool {
        let size = pixels(crop)
        return abs(size.width / size.height - 1) > Self.squareTolerance
    }

    /// Stands a lying crop up, or the other way round, leaving the photo as it is.
    public mutating func turnShape() {
        let size = pixels(crop)
        setLargest(aspect: size.height / size.width)
    }

    /// Turning a crop this close to square would change nothing to see.
    private static let squareTolerance = 0.01

    // MARK: Gestures

    public enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight

        /// Which way is out of the crop.
        public var direction: (x: Double, y: Double) {
            switch self {
            case .topLeft: (-1, -1)
            case .topRight: (1, -1)
            case .bottomLeft: (-1, 1)
            case .bottomRight: (1, 1)
            }
        }
    }

    /// Moves one corner by `distance`, as far as the photo reaches; the opposite one stays. A held shape keeps its shape.
    public mutating func drag(_ corner: Corner, by distance: CGSize) {
        let (center, size) = shown
        let out = corner.direction
        let (across, down) = (onPhoto(CGSize(width: out.x, height: 0)), onPhoto(CGSize(width: 0, height: out.y)))
        let fixed = center.moved(across, by: -size.width / 2).moved(down, by: -size.height / 2)
        let smallest = min(minimumSide, size.width, size.height)
        let target = CGSize(width: size.width + distance.width * out.x, height: size.height + distance.height * out.y)
        var new = size
        if shape == .free {
            func setWidth() {
                let reach = min(reach(from: fixed, along: across), reach(from: fixed.moved(down, by: new.height), along: across))
                new.width = max(smallest, min(target.width, reach))
            }
            func setHeight() {
                let reach = min(reach(from: fixed, along: down), reach(from: fixed.moved(across, by: new.width), along: down))
                new.height = max(smallest, min(target.height, reach))
            }
            // The side that shrinks goes first: on a straightened photo it makes room for the other.
            if target.width < size.width {
                setWidth()
                setHeight()
            } else {
                setHeight()
                setWidth()
            }
        } else {
            let wanted = (target.width / size.width + target.height / size.height) / 2
            let sides = [
                CGSize(width: across.width * size.width, height: across.height * size.width),
                CGSize(width: down.width * size.height, height: down.height * size.height),
            ]
            let diagonal = CGSize(width: sides[0].width + sides[1].width, height: sides[0].height + sides[1].height)
            let limit = (sides + [diagonal]).map { reach(from: fixed, along: $0) }.min() ?? 1
            let scale = max(smallest / min(size.width, size.height), min(wanted, limit))
            new = CGSize(width: size.width * scale, height: size.height * scale)
        }
        // Nowhere to go: the crop asked for stays, so leveling still gives back what straightening took.
        guard !Self.isClose(new, size) else { return }
        set(center: fixed.moved(across, by: new.width / 2).moved(down, by: new.height / 2), size: new)
    }

    /// Slides the photo under the crop by `distance`, then enlarges it `magnification` times around the crop's center.
    public mutating func movePhoto(by distance: CGSize, magnification: Double = 1) {
        let (center, size) = shown
        let moved = center.moved(onPhoto(distance), by: -1)
        let smallest = min(1, minimumSide / min(size.width, size.height))
        let scale = min(max(smallest, 1 / max(magnification, .ulpOfOne)), growth)
        guard abs(scale - 1) > 1e-6 else {
            // The size asked for, not the fitted one, so a crop shrunk by straightening still grows back.
            set(center: moved, size: pixels(crop))
            framing.crop = centeredOnShown
            return
        }
        set(center: moved, size: CGSize(width: size.width * scale, height: size.height * scale))
        framing.crop = framing.shownCrop(of: photo)
    }

    /// How many times larger the crop could be and still fit on the photo, held to its shape.
    private var growth: Double {
        let size = shown.size
        let (cosine, sine) = (cos(angle), abs(sin(angle)))
        return max(
            1,
            min(
                turnedPhoto.width / (size.width * cosine + size.height * sine),
                turnedPhoto.height / (size.width * sine + size.height * cosine)))
    }

    // MARK: Storage

    private var crop: Framing.Crop { framing.crop ?? Framing.Crop() }

    /// What the photo shows without a crop, turned with it.
    private static func uncropped(_ framing: Framing, photo: CGSize, process: RenderProcess) -> Framing.Crop {
        let frame = process.uncroppedFrame(of: photo)
        return framing.quarterTurns.isMultiple(of: 2) ? frame : Framing.Crop(width: frame.height, height: frame.width)
    }

    /// A level crop as large as the photo can only be in its middle.
    private var isUncropped: Bool {
        let crop = framing.straightenDegrees == 0 ? framing.shownCrop(of: photo) : crop
        return Self.isClose(crop, Self.uncropped(framing, photo: photo, process: process))
    }

    private static func isClose(_ one: Framing, _ other: Framing) -> Bool {
        one.isFlipped == other.isFlipped && one.quarterTurns == other.quarterTurns
            && abs(one.straightenDegrees - other.straightenDegrees) < 1e-6 && isClose(one.crop, other.crop)
    }

    /// Within rounding, and well within a pixel.
    private static func isClose(_ one: Framing.Crop?, _ other: Framing.Crop?) -> Bool {
        guard let one, let other else { return one == other }
        let differences = [
            one.centerX - other.centerX, one.centerY - other.centerY, one.width - other.width, one.height - other.height,
        ]
        return differences.allSatisfy { abs($0) < 1e-5 }
    }

    /// In pixels.
    private static func isClose(_ one: CGSize, _ other: CGSize) -> Bool {
        abs(one.width - other.width) < 0.01 && abs(one.height - other.height) < 0.01
    }

    private var centeredOnShown: Framing.Crop {
        let shown = framing.shownCrop(of: photo)
        return Framing.Crop(centerX: shown.centerX, centerY: shown.centerY, width: crop.width, height: crop.height)
    }

    /// A tenth of the short side: less would leave too few pixels to print. On a long panorama, the least the render takes.
    private var minimumSide: Double {
        max(min(photo.width, photo.height) / 10, max(photo.width, photo.height) * Framing.Crop.minimumSide)
    }

    private func pixels(_ crop: Framing.Crop) -> CGSize {
        CGSize(width: crop.width * turnedPhoto.width, height: crop.height * turnedPhoto.height)
    }

    private mutating func set(center: CGPoint, size: CGSize) {
        framing.crop = Framing.Crop(
            centerX: center.x / turnedPhoto.width, centerY: center.y / turnedPhoto.height,
            width: size.width / turnedPhoto.width, height: size.height / turnedPhoto.height)
    }

    private mutating func setLargest(aspect: Double) {
        let width = min(turnedPhoto.width, turnedPhoto.height * aspect)
        set(center: CGPoint(x: turnedPhoto.width / 2, y: turnedPhoto.height / 2), size: CGSize(width: width, height: width / aspect))
    }

    /// How many times `step` can be taken from `point` before leaving the photo.
    private func reach(from point: CGPoint, along step: CGSize) -> Double {
        func steps(_ position: Double, _ step: Double, _ side: Double) -> Double {
            // Below this a step is rounding, not a direction.
            guard abs(step) > 1e-9 else { return .infinity }
            return max(0, (step > 0 ? side - position : -position) / step)
        }
        return min(steps(point.x, step.width, turnedPhoto.width), steps(point.y, step.height, turnedPhoto.height))
    }
}

extension CGPoint {
    fileprivate func moved(_ step: CGSize, by count: Double) -> CGPoint {
        CGPoint(x: x + step.width * count, y: y + step.height * count)
    }
}

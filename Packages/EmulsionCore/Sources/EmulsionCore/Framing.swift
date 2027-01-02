import CoreGraphics
import Foundation

/// How one photo is cropped, straightened, turned and flipped. It moves the finished picture, so grain, halation and a
/// light leak are cropped and enlarged with it, as when a negative is cropped in the enlarger (docs/ENGINE.md, "Framing").
/// Applied in this order: flip, quarter turns, straighten, crop. A framing belongs to its photo; no recipe carries one.
public struct Framing: Codable, Hashable, Sendable {
    /// Mirrored left to right.
    public var isFlipped = false
    /// Clockwise quarter turns (0…3).
    public var quarterTurns = 0
    /// Clockwise rotation of the photo behind the crop, in degrees (`straightenRange`).
    public var straightenDegrees = 0.0
    /// Nil keeps the whole frame, or as much of its shape as fits once straightened. The digicam process then keeps its
    /// own 4:3 frame; a crop here replaces it, so changing looks never moves the crop.
    public var crop: Crop?

    /// A crop as fractions of the turned photo, so it is the same at every size.
    public struct Crop: Codable, Hashable, Sendable {
        /// The point of the photo at the crop's center, from the top left (0…1). Straightening turns the photo around it.
        public var centerX: Double
        public var centerY: Double
        /// The crop's sides over the turned photo's width and height.
        public var width: Double
        public var height: Double

        public init(centerX: Double = 0.5, centerY: Double = 0.5, width: Double = 1, height: Double = 1) {
            (self.centerX, self.centerY) = (centerX, centerY)
            (self.width, self.height) = (width, height)
        }

        /// A crop side is never less of the photo than this, so a damaged value can't leave an empty picture.
        public static let minimumSide = 0.02
        /// A crop of a wide photo straightened by 45° can be √2 times as tall as the photo.
        static let maximumSide = 2.0.squareRoot()

        func clamped() -> Crop {
            Crop(
                centerX: centerX.clamped(to: 0...1), centerY: centerY.clamped(to: 0...1),
                width: width.clamped(to: Self.minimumSide...Self.maximumSide),
                height: height.clamped(to: Self.minimumSide...Self.maximumSide))
        }
    }

    public static let straightenRange = -45.0...45.0

    public init() {}

    /// Every value brought into range, as the render does.
    public func clamped() -> Framing {
        var framing = self
        framing.quarterTurns = ((quarterTurns % 4) + 4) % 4
        framing.straightenDegrees = straightenDegrees.clamped(to: Self.straightenRange)
        framing.crop = crop?.clamped()
        return framing
    }

    /// Turns the framed picture a quarter turn clockwise; the crop keeps what it shows.
    public mutating func turnClockwise() {
        self = clamped()
        quarterTurns = (quarterTurns + 1) % 4
        crop = crop.map { Crop(centerX: 1 - $0.centerY, centerY: $0.centerX, width: $0.height, height: $0.width) }
    }

    /// Mirrors the framed picture left to right; the crop keeps what it shows.
    public mutating func flip() {
        self = clamped()
        isFlipped.toggle()
        quarterTurns = (4 - quarterTurns) % 4
        straightenDegrees = -straightenDegrees
        crop = crop.map { Crop(centerX: 1 - $0.centerX, centerY: $0.centerY, width: $0.width, height: $0.height) }
    }
}

extension Framing {
    /// A field a file lacks keeps its default, as in `Adjustments`.
    public init(from decoder: any Decoder) throws {
        self.init()
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        isFlipped = try saved.decodeIfPresent(Bool.self, forKey: .isFlipped) ?? isFlipped
        quarterTurns = try saved.decodeIfPresent(Int.self, forKey: .quarterTurns) ?? quarterTurns
        straightenDegrees = try saved.decodeIfPresent(Double.self, forKey: .straightenDegrees) ?? straightenDegrees
        crop = try saved.decodeIfPresent(Crop.self, forKey: .crop)
    }
}

/// Where the framing puts a photo's pixels. Coordinates here are Core Image's and Core Graphics': the origin at the
/// bottom left.
extension Framing {
    struct Placement {
        /// From the photo, its origin at 0, to the framed picture, its origin at 0.
        let transform: CGAffineTransform
        /// The framed picture's size, in whole pixels.
        let size: CGSize
        /// Whether pixels land between pixels. Turns, flips and crops alone only move whole pixels.
        let resamples: Bool
    }

    /// The placement of a photo of `photo` pixels, its crop fitted onto it.
    func placement(of photo: CGSize) -> Placement {
        let framing = clamped()
        let (turn, turned) = framing.turning(photo)
        let (center, fitted) = framing.fittedCrop(on: turned)
        let angle = framing.straightenDegrees * .pi / 180
        let (x, y) = (center.x, turned.height - center.y)
        guard angle != 0 else {
            // The size first, so moving a crop never changes it and a square one stays square.
            let size = CGSize(width: max(1, fitted.width.rounded()), height: max(1, fitted.height.rounded()))
            let origin = CGPoint(
                x: (x - size.width / 2).rounded().clamped(to: 0...(turned.width - size.width)),
                y: (y - size.height / 2).rounded().clamped(to: 0...(turned.height - size.height)))
            return Placement(
                transform: turn.concatenating(CGAffineTransform(translationX: -origin.x, y: -origin.y)), size: size, resamples: false)
        }
        let size = CGSize(width: max(1, fitted.width.rounded(.down)), height: max(1, fitted.height.rounded(.down)))
        let straighten = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .rotated(by: -angle).translatedBy(x: -x, y: -y)
        return Placement(transform: turn.concatenating(straighten), size: size, resamples: true)
    }

    /// The crop's center, from the top left, and size in pixels of the `turned` photo. A crop that reaches past the photo
    /// is shrunk around its center, then moved, until all of it is on the photo, so no straightening shows an empty corner.
    private func fittedCrop(on turned: CGSize) -> (center: CGPoint, size: CGSize) {
        let crop = crop ?? Crop()
        let angle = straightenDegrees * .pi / 180
        let (cosine, sine) = (cos(angle), abs(sin(angle)))
        let (width, height) = (crop.width * turned.width, crop.height * turned.height)
        // The half-sides of the box on the photo around the turned crop.
        let (halfWidth, halfHeight) = ((width * cosine + height * sine) / 2, (width * sine + height * cosine) / 2)
        let scale = min(1, turned.width / 2 / halfWidth, turned.height / 2 / halfHeight)
        func center(_ fraction: Double, _ side: Double, _ half: Double) -> Double {
            let margin = min(scale * half, side / 2)
            return (fraction * side).clamped(to: margin...(side - margin))
        }
        let point = CGPoint(
            x: center(crop.centerX, turned.width, halfWidth), y: center(crop.centerY, turned.height, halfHeight))
        return (point, CGSize(width: scale * width, height: scale * height))
    }

    /// The crop as the render shows it: fitted onto a photo of `photo` pixels, before rounding to whole ones.
    public func shownCrop(of photo: CGSize) -> Crop {
        let framing = clamped()
        let turned = framing.turnedSize(of: photo)
        let (center, size) = framing.fittedCrop(on: turned)
        return Crop(
            centerX: center.x / turned.width, centerY: center.y / turned.height,
            width: size.width / turned.width, height: size.height / turned.height)
    }

    /// A photo's size once its quarter turns are made.
    public func turnedSize(of photo: CGSize) -> CGSize {
        quarterTurns.isMultiple(of: 2) ? photo : CGSize(width: photo.height, height: photo.width)
    }

    /// How much longer a photo's long edge is than its framed picture's: a preview develops this much larger, so a tight
    /// crop is as sharp as the whole photo.
    public func enlargement(of photo: CGSize) -> CGFloat {
        let framed = placement(of: photo).size
        return max(photo.width, photo.height) / max(framed.width, framed.height)
    }

    /// The flip and quarter turns, exact in whole pixels, and the turned photo's size.
    private func turning(_ photo: CGSize) -> (CGAffineTransform, CGSize) {
        let (width, height) = (photo.width, photo.height)
        let turned = turnedSize(of: photo)
        let flip = isFlipped ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0) : .identity
        switch quarterTurns {
        case 1: return (flip.concatenating(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)), turned)
        case 2: return (flip.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)), turned)
        case 3: return (flip.concatenating(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)), turned)
        default: return (flip, turned)
        }
    }
}

extension RenderProcess {
    /// What a photo without a crop of its own shows, as a crop of the upright photo: all of it, or the digicam's 4:3 frame.
    public func uncroppedFrame(of photo: CGSize) -> Framing.Crop {
        guard self == .digicam else { return Framing.Crop() }
        let frame = Renderer.sensorShape(within: photo)
        return Framing.Crop(width: frame.width / photo.width, height: frame.height / photo.height)
    }
}

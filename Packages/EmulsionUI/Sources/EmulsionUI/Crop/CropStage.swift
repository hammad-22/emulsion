import EmulsionCore
import EmulsionKit
import SwiftUI

/// The photo behind its crop. Drag a corner to change the crop; drag or pinch the photo to move and enlarge it under
/// the crop. The whole photo is rendered once and moved with view transforms, so nothing develops during a gesture.
public struct CropStage: View {
    private let url: URL
    private let adjustments: Adjustments
    @Binding private var draft: CropDraft

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CropDrag?

    /// `adjustments` are the photo's edit; the stage replaces their framing with `draft`.
    public init(url: URL, adjustments: Adjustments, draft: Binding<CropDraft>) {
        self.url = url
        self.adjustments = adjustments
        _draft = draft
    }

    public var body: some View {
        GeometryReader { geometry in
            let viewport = viewport(in: geometry.size)
            let frame = viewport.frame(of: draft)
            ZStack {
                photo(viewport, in: geometry.size)
                CropShade(frame: frame).fill(.black.opacity(0.68), style: FillStyle(eoFill: true))
                Group {
                    CropGrid().stroke(.white.opacity(0.45), lineWidth: 1)
                    Rectangle().stroke(.white, lineWidth: 1.5)
                }
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                Color.clear
                    .contentShape(.rect)
                    .modifier(CropTouch(gesture: movePhoto(in: geometry.size)) { end(.photo) })
                ForEach(CropDraft.Corner.allCases, id: \.self) { corner in
                    CropCornerHandle(corner: corner)
                        .position(
                            x: corner.direction.x < 0 ? frame.minX : frame.maxX,
                            y: corner.direction.y < 0 ? frame.minY : frame.maxY
                        )
                        .modifier(CropTouch(gesture: dragCorner(corner, in: geometry.size)) { end(.corner(corner)) })
                }
            }
        }
        .clipped()
        // Left is left whatever the language: the crop is a place on the photo.
        .environment(\.layoutDirection, .leftToRight)
        .modifier(CropStageAccessibility(draft: $draft))
    }

    /// Still while a corner is dragged, so the corner stays under the finger; the crop fills the stage again afterwards.
    private func viewport(in stage: CGSize) -> CropViewport {
        if let drag, drag.target != .photo, drag.start.quarterTurns == draft.quarterTurns, drag.start.isFlipped == draft.isFlipped {
            return CropViewport(showing: drag.start, in: stage)
        }
        return CropViewport(showing: draft, in: stage)
    }

    private func photo(_ viewport: CropViewport, in stage: CGSize) -> some View {
        let upright = draft.photo
        // Laid out at one size, whatever the crop and turn, so no gesture or button asks for another render.
        let onItsSide = CGSize(width: upright.height, height: upright.width)
        let whole =
            max(CropViewport.scale(fitting: upright, in: stage), CropViewport.scale(fitting: onItsSide, in: stage)) * Self.detailScale
        let offset = viewport.photoOffset(of: draft)
        return RenderedPhoto(url: url, adjustments: wholePhoto)
            .frame(width: upright.width * whole, height: upright.height * whole)
            .scaleEffect(x: draft.isFlipped ? -1 : 1)
            .rotationEffect(.degrees(Double(draft.quarterTurns) * 90))
            .scaleEffect(viewport.scale / whole)
            .offset(offset)
            .frame(width: stage.width, height: stage.height)
            .rotationEffect(.degrees(draft.straightenDegrees))
    }

    /// Larger than the stage, so an enlarged photo stays sharp.
    private static let detailScale: CGFloat = 2

    /// A whole-photo crop, not none, so the digicam shows what is around its own frame too.
    private var wholePhoto: Adjustments {
        var whole = adjustments
        whole.framing = Framing()
        whole.framing.crop = adjustments.process == .digicam ? Framing.Crop() : nil
        return whole
    }

    private func dragCorner(_ corner: CropDraft.Corner, in stage: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { move(.corner(corner), translation: $0.translation, in: stage) }
    }

    private func movePhoto(in stage: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .simultaneously(with: MagnifyGesture(minimumScaleDelta: 0))
            .onChanged {
                move(.photo, translation: $0.first?.translation ?? .zero, magnification: $0.second?.magnification, in: stage)
            }
    }

    private func move(_ target: CropDrag.Target, translation: CGSize, magnification: CGFloat? = nil, in stage: CGSize) {
        var drag = drag ?? CropDrag(target, of: draft, translation: translation, magnification: magnification)
        // A second finger somewhere else waits for the first.
        guard drag.target == target else { return }
        draft = drag.move(draft, translation: translation, magnification: magnification, in: stage)
        self.drag = drag
    }

    private func end(_ target: CropDrag.Target) {
        guard drag?.target == target else { return }
        withAnimation(reduceMotion ? nil : .snappy) { drag = nil }
    }
}

/// Reports a gesture's end even when the system cancels it.
private struct CropTouch<Touch: Gesture>: ViewModifier {
    let gesture: Touch
    let ended: () -> Void
    @GestureState private var isActive = false

    func body(content: Content) -> some View {
        content
            .gesture(gesture.updating($isActive) { _, isActive, _ in isActive = true })
            .onChange(of: isActive) { _, isActive in
                if !isActive { ended() }
            }
    }
}

/// Everything outside the crop.
private struct CropShade: Shape {
    var frame: CGRect
    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRect(frame)
        return path
    }
}

/// Lines at the thirds.
private struct CropGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for third in [1.0 / 3, 2.0 / 3] {
            let (x, y) = (rect.minX + rect.width * third, rect.minY + rect.height * third)
            path.addLines([CGPoint(x: x, y: rect.minY), CGPoint(x: x, y: rect.maxY)])
            path.addLines([CGPoint(x: rect.minX, y: y), CGPoint(x: rect.maxX, y: y)])
        }
        return path
    }
}

private struct CropCornerHandle: View {
    let corner: CropDraft.Corner

    private let length: CGFloat = 22
    private let size = FilmLabLayout.minimumControlHeight

    var body: some View {
        Path { path in
            let middle = CGPoint(x: size / 2, y: size / 2)
            path.addLines([
                CGPoint(x: middle.x - corner.direction.x * length, y: middle.y), middle,
                CGPoint(x: middle.x, y: middle.y - corner.direction.y * length),
            ])
        }
        .stroke(.white, lineWidth: 4)
        .frame(width: size, height: size)
        .contentShape(.rect)
    }
}

/// One element for the photo and its crop, with every gesture as an action.
private struct CropStageAccessibility: ViewModifier {
    @Binding var draft: CropDraft

    private static let zoomStep = 1.25
    /// The share of the crop a move or a resize covers.
    private static let moveStep = 0.1

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Crop")
            .accessibilityValue(value)
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("crop-stage")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: draft.movePhoto(by: .zero, magnification: Self.zoomStep)
                case .decrement: draft.movePhoto(by: .zero, magnification: 1 / Self.zoomStep)
                @unknown default: break
                }
            }
            .accessibilityActions {
                Button("Move crop left") { move(-1, 0) }
                Button("Move crop right") { move(1, 0) }
                Button("Move crop up") { move(0, -1) }
                Button("Move crop down") { move(0, 1) }
                if draft.shape == .free {
                    Button("Make narrower") { resize(-1, 0) }
                    Button("Make wider") { resize(1, 0) }
                    Button("Make shorter") { resize(0, -1) }
                    Button("Make taller") { resize(0, 1) }
                }
            }
    }

    /// Everything an action here or a button beside the stage can change.
    private var value: String {
        let (crop, photo) = (draft.shown, draft.turnedPhoto)
        let (width, height) = (crop.size.width / photo.width, crop.size.height / photo.height)
        let (x, y) = (crop.center.x / photo.width, crop.center.y / photo.height)
        let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))
        var parts = [
            draft.shape.accessibilityLabel,
            String(localized: "\(width.formatted(percent)) of the width"), String(localized: "\(height.formatted(percent)) of the height"),
        ]
        if max(abs(x - 0.5), abs(y - 0.5)) >= 0.005 {
            parts.append(String(localized: "centered \(x.formatted(percent)) across and \(y.formatted(percent)) down"))
        }
        if draft.quarterTurns != 0 { parts.append(String(localized: "turned \(draft.quarterTurns * 90) degrees")) }
        if draft.isFlipped { parts.append(String(localized: "flipped")) }
        return parts.formatted(.list(type: .and, width: .narrow))
    }

    private func move(_ x: Double, _ y: Double) {
        let size = draft.shown.size
        draft.movePhoto(by: CGSize(width: -x * size.width * Self.moveStep, height: -y * size.height * Self.moveStep))
    }

    /// From the bottom right, or from the top left when the photo ends there.
    private func resize(_ x: Double, _ y: Double) {
        let size = draft.shown.size
        let change = CGSize(width: x * size.width * Self.moveStep, height: y * size.height * Self.moveStep)
        draft.drag(.bottomRight, by: change)
        let now = draft.shown.size
        // Within half a pixel nothing moved.
        guard abs(now.width - size.width) + abs(now.height - size.height) < 0.5 else { return }
        draft.drag(.topLeft, by: CGSize(width: -change.width, height: -change.height))
    }
}

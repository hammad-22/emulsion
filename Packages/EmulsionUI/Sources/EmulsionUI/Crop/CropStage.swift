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
    @State private var drag: Drag?
    /// Once enlarged, the photo is rendered larger and stays so.
    @State private var isDetailed = false
    @GestureState private var isGesturing = false

    /// `adjustments` are the photo's edit; the stage replaces their framing with `draft`.
    public init(url: URL, adjustments: Adjustments, draft: Binding<CropDraft>) {
        self.url = url
        self.adjustments = adjustments
        _draft = draft
    }

    private struct Drag {
        /// Nil while the photo itself moves.
        let corner: CropDraft.Corner?
        let start: CropDraft
    }

    public var body: some View {
        GeometryReader { geometry in
            let viewport = viewport(in: geometry.size)
            let frame = viewport.frame(of: draft)
            ZStack {
                photo(viewport, in: geometry.size)
                CropShade(frame: frame).fill(.black.opacity(0.68), style: FillStyle(eoFill: true))
                CropGrid(frame: frame).stroke(.white.opacity(0.45), lineWidth: 1)
                CropEdge(frame: frame).stroke(.white, lineWidth: 1.5)
                Color.clear
                    .contentShape(.rect)
                    .gesture(movePhoto(viewport))
                ForEach(CropDraft.Corner.allCases, id: \.self) { corner in
                    CropCornerHandle(corner: corner)
                        .position(
                            x: corner.direction.x < 0 ? frame.minX : frame.maxX,
                            y: corner.direction.y < 0 ? frame.minY : frame.maxY
                        )
                        .gesture(dragCorner(corner, viewport))
                }
            }
        }
        .clipped()
        // Left is left whatever the language: the crop is a place on the photo.
        .environment(\.layoutDirection, .leftToRight)
        .onChange(of: isGesturing) { _, isGesturing in
            if !isGesturing { withAnimation(reduceMotion ? nil : .snappy) { drag = nil } }
        }
        .modifier(CropStageAccessibility(draft: $draft))
    }

    /// Still while a corner is dragged, so the corner stays under the finger; the crop fills the stage again afterwards.
    private func viewport(in stage: CGSize) -> CropViewport {
        CropViewport(showing: drag.flatMap { $0.corner == nil ? nil : $0.start } ?? draft, in: stage)
    }

    private func photo(_ viewport: CropViewport, in stage: CGSize) -> some View {
        let turned = draft.turnedPhoto
        let upright = draft.quarterTurns.isMultiple(of: 2) ? turned : CGSize(width: turned.height, height: turned.width)
        // Laid out at one size, whatever the crop, so moving it never asks for another render.
        let whole = CropViewport.scale(fitting: turned, in: stage) * (isDetailed ? Self.detailScale : 1)
        let offset = viewport.photoOffset(of: draft)
        return RenderedPhoto(url: url, adjustments: wholePhoto)
            .frame(width: upright.width * whole, height: upright.height * whole)
            .scaleEffect(x: draft.isFlipped ? -1 : 1)
            .rotationEffect(.degrees(Double(draft.quarterTurns) * 90))
            .scaleEffect(viewport.scale / whole)
            .offset(offset)
            .frame(width: stage.width, height: stage.height)
            .rotationEffect(.degrees(draft.straightenDegrees))
            .onChange(of: viewport.scale > CropViewport.scale(fitting: turned, in: stage) * 1.01, initial: true) { _, isEnlarged in
                if isEnlarged { isDetailed = true }
            }
    }

    private static let detailScale: CGFloat = 2

    /// A whole-photo crop, not none, so the digicam shows what is around its own frame too.
    private var wholePhoto: Adjustments {
        var whole = adjustments
        whole.framing = Framing()
        whole.framing.crop = adjustments.process == .digicam ? Framing.Crop() : nil
        return whole
    }

    private func begin(_ corner: CropDraft.Corner?) -> Drag? {
        if drag == nil { drag = Drag(corner: corner, start: draft) }
        // A second finger on another corner waits for the first.
        return drag?.corner == corner ? drag : nil
    }

    private func dragCorner(_ corner: CropDraft.Corner, _ viewport: CropViewport) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($isGesturing) { _, isGesturing, _ in isGesturing = true }
            .onChanged { value in
                guard let drag = begin(corner) else { return }
                var next = drag.start
                next.drag(corner, by: viewport.distance(value.translation))
                draft = next
            }
    }

    private func movePhoto(_ viewport: CropViewport) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .simultaneously(with: MagnifyGesture(minimumScaleDelta: 0))
            .updating($isGesturing) { _, isGesturing, _ in isGesturing = true }
            .onChanged { value in
                guard let drag = begin(nil) else { return }
                var next = drag.start
                // In pixels at the start of the gesture, before the pinch changed the scale.
                let start = CropViewport.scale(fitting: drag.start.shown.size, in: viewport.stage)
                let translation = value.first?.translation ?? .zero
                next.movePhoto(
                    by: CGSize(width: translation.width / start, height: translation.height / start),
                    magnification: Double(value.second?.magnification ?? 1))
                draft = next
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

private struct CropEdge: Shape {
    var frame: CGRect
    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path { Path(frame) }
}

/// Lines at the thirds.
private struct CropGrid: Shape {
    var frame: CGRect
    var animatableData: CGRect.AnimatableData {
        get { frame.animatableData }
        set { frame.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for third in [1.0 / 3, 2.0 / 3] {
            let (x, y) = (frame.minX + frame.width * third, frame.minY + frame.height * third)
            path.addLines([CGPoint(x: x, y: frame.minY), CGPoint(x: x, y: frame.maxY)])
            path.addLines([CGPoint(x: frame.minX, y: y), CGPoint(x: frame.maxX, y: y)])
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

    private var value: Text {
        let (size, photo) = (draft.shown.size, draft.turnedPhoto)
        let (width, height) = (size.width / photo.width, size.height / photo.height)
        return Text(
            "\(draft.shape.accessibilityLabel), \(width, format: .percent.precision(.fractionLength(0))) of the width, \(height, format: .percent.precision(.fractionLength(0))) of the height"
        )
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
        guard now == size else { return }
        draft.drag(.topLeft, by: CGSize(width: -change.width, height: -change.height))
    }
}

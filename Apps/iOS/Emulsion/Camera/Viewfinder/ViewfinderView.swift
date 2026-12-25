import EmulsionKit
import EmulsionUI
import SwiftUI

struct ViewfinderView<Accessory: View>: View {
    let model: CameraModel
    let dismissOverlay: (() -> Void)?
    let openLatestPhoto: () -> Void
    @ViewBuilder let accessory: Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var display = ViewfinderDisplay()
    @State private var aspectRatio: CGFloat?
    @State private var size = CGSize.zero
    /// As the picture on screen, which a camera switch leaves up until the new camera's first frame.
    @State private var isMirrored = false
    /// Larger frames cost render time without visible gain on a phone.
    private let maxPixels: CGFloat = 1920
    private let swipeDistance: CGFloat = 60

    var body: some View {
        image
            .overlay { paused }
            .overlay(alignment: .topLeading) { timingOverlay }
            .task { await model.attachViewfinder(ViewfinderLayer(display.view.layer)) }
            .task { await display.followDirections { model.follow($0) } }
            .task(id: pixels) { await showFrames(maxDimension: pixels) }
    }

    private var image: some View {
        ViewfinderLayerView(display: display)
            .aspectRatio(aspectRatio ?? uprightAspectRatioBeforeFirstFrame, contentMode: .fit)
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .modifier(ShutterBlink(captureCount: model.captureCount))
            .overlay { if !isCovered { focusTarget } }
            .overlay { if !isCovered { FocusReticle(point: model.focusPoint.map(mirrored)) } }
            .overlay(alignment: .bottom) { if !isCovered { accessory } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The pause message covers the picture. Hiding what is under it from accessibility still left it in the
    /// element tree, so it is removed.
    private var isCovered: Bool { model.visibleInterruption != nil }

    private var focusTarget: some View {
        Color.clear
            .contentShape(.rect)
            .onTapGesture { activate(at: $0) }
            .gesture(swipeToLatestPhoto)
            .accessibilityElement()
            .accessibilityLabel("Viewfinder")
            .accessibilityHint(dismissOverlay == nil ? "Double-tap to focus and expose on the center" : "Double-tap to dismiss filters")
            .accessibilityAction { activate(at: CGPoint(x: size.width / 2, y: size.height / 2)) }
            .accessibilityIdentifier(AccessibilityID.viewfinder)
    }

    @ViewBuilder private var paused: some View {
        if let interruption = model.visibleInterruption {
            CameraPausedView(interruption: interruption)
        }
    }

    @ViewBuilder private var timingOverlay: some View {
        #if DEBUG
            if ViewfinderTimingOverlay.isEnabled { ViewfinderTimingOverlay(model: model).padding(8) }
        #endif
    }

    private var uprightAspectRatioBeforeFirstFrame: CGFloat { verticalSizeClass == .compact ? 4 / 3 : 3 / 4 }

    private var pixels: CGFloat { min(max(size.width, size.height) * displayScale, maxPixels).rounded() }

    private func showFrames(maxDimension: CGFloat) async {
        guard maxDimension > 0 else { return }
        for await frame in model.viewfinderImages(maxDimension: maxDimension) {
            let mirrors = frame.isMirrored(in: model.directions)
            display.show(frame, isMirrored: mirrors, animated: !reduceMotion)
            if isMirrored != mirrors { isMirrored = mirrors }
            if aspectRatio != frame.aspectRatio { aspectRatio = frame.aspectRatio }
        }
    }

    private var swipeToLatestPhoto: some Gesture {
        DragGesture(minimumDistance: swipeDistance).onEnded { drag in
            // The photo being taken isn't in the library yet.
            guard !model.isCapturing, abs(drag.translation.width) > 2 * abs(drag.translation.height) else { return }
            openLatestPhoto()
        }
    }

    private func activate(at location: CGPoint) {
        if let dismissOverlay {
            dismissOverlay()
            return
        }
        guard size.width > 0, size.height > 0 else { return }
        let point = CGPoint(x: location.x / size.width, y: location.y / size.height)
        Task { await model.focus(at: mirrored(point)) }
    }

    /// Between the picture as shown and the camera's frame; its own inverse.
    private func mirrored(_ point: CGPoint) -> CGPoint {
        isMirrored ? CGPoint(x: 1 - point.x, y: point.y) : point
    }
}

private struct ShutterBlink: ViewModifier {
    let captureCount: Int

    private static let peakOpacity = 0.8
    private static let closeDuration = 0.04
    private static let openDuration = 0.18

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: captureCount) { view, blink in
            view.overlay { Color.black.opacity(blink).allowsHitTesting(false) }
        } keyframes: { _ in
            LinearKeyframe(Self.peakOpacity, duration: Self.closeDuration)
            LinearKeyframe(0, duration: Self.openDuration)
        }
    }
}

extension CameraModel {
    /// Why the pause message covers the viewfinder, or nil when it doesn't.
    var visibleInterruption: CameraInterruption? {
        if case .interrupted(let interruption) = status { interruption } else { nil }
    }
}

private struct CameraPausedView: View {
    let interruption: CameraInterruption

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(description).foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .accessibilityIdentifier(AccessibilityID.cameraPaused)
    }

    private var symbol: String {
        switch interruption {
        case .systemPressure: "thermometer.high"
        case .multipleForegroundApps: "rectangle.split.2x1"
        case .inUseByAnotherApp, .other: "pause.circle"
        }
    }

    private var title: LocalizedStringKey {
        switch interruption {
        case .inUseByAnotherApp: "Camera in Use"
        case .systemPressure: "Camera Cooling Down"
        case .multipleForegroundApps, .other: "Camera Paused"
        }
    }

    private var description: LocalizedStringKey {
        switch interruption {
        case .inUseByAnotherApp: "Another app is using the camera. It comes back when that app lets go."
        case .multipleForegroundApps: "The camera works when Emulsion is the only app on screen."
        case .systemPressure: "iPhone is too warm to use the camera. It comes back when it cools down."
        case .other: "The camera comes back automatically."
        }
    }
}

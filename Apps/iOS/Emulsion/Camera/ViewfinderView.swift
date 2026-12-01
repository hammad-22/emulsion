import EmulsionKit
import EmulsionUI
import SwiftUI

struct ViewfinderView<Accessory: View>: View {
    let model: CameraModel
    let dismissOverlay: (() -> Void)?
    @ViewBuilder let accessory: Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var display = ViewfinderDisplay()
    @State private var aspectRatio: CGFloat?
    @State private var size = CGSize.zero
    /// Larger frames cost render time without visible gain on a phone.
    private let maxPixels: CGFloat = 1920

    var body: some View {
        image
            .overlay { paused }
            .overlay(alignment: .topLeading) { timingOverlay }
            .task { await model.attachViewfinder(ViewfinderLayer(display.view.layer)) }
            .task(id: pixels) { await showFrames(maxDimension: pixels) }
    }

    private var image: some View {
        ViewfinderLayerView(display: display)
            .aspectRatio(aspectRatio ?? uprightAspectRatioBeforeFirstFrame, contentMode: .fit)
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .modifier(ShutterBlink(captureCount: model.captureCount))
            .contentShape(.rect)
            .onTapGesture { activate(at: $0) }
            .accessibilityElement()
            .accessibilityLabel("Viewfinder")
            .accessibilityHint(dismissOverlay == nil ? "Double-tap to focus and expose on the centre" : "Double-tap to dismiss filters")
            .accessibilityAction { activate(at: CGPoint(x: size.width / 2, y: size.height / 2)) }
            .accessibilityIdentifier(AccessibilityID.viewfinder)
            .overlay { FocusReticle(point: model.focusPoint) }
            .overlay(alignment: .bottom) { accessory }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var paused: some View {
        if case .interrupted(let interruption) = model.status {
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
            display.show(frame, animated: !reduceMotion)
            let aspect = CGFloat(frame.image.width) / CGFloat(frame.image.height)
            if aspectRatio != aspect { aspectRatio = aspect }
        }
    }

    private func activate(at location: CGPoint) {
        if let dismissOverlay {
            dismissOverlay()
            return
        }
        guard size.width > 0, size.height > 0 else { return }
        let point = CGPoint(x: location.x / size.width, y: location.y / size.height)
        Task { await model.focus(at: point) }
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

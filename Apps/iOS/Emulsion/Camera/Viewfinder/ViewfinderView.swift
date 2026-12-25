import EmulsionKit
import EmulsionUI
import SwiftUI
import UIKit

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
            .overlay { if !isCovered { focusTarget } }
            .overlay { FocusReticle(point: model.focusPoint) }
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

@MainActor
private final class ViewfinderDisplay {
    let view = UIView()
    private var zoom: LensOption?
    private static let lensDissolveDuration = 0.22

    init() {
        view.backgroundColor = .black
        view.layer.contentsGravity = .resizeAspect
        // Taps go to SwiftUI's gesture, which knows the picture's size.
        view.isUserInteractionEnabled = false
    }

    func show(_ frame: CameraModel.ViewfinderImage, animated: Bool) {
        let layer = view.layer
        if animated, let zoom, let nextZoom = frame.zoom, zoom != nextZoom {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = Self.lensDissolveDuration
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(transition, forKey: "lensDissolve")
        }
        zoom = frame.zoom
        layer.contents = frame.image
    }
}

private struct ViewfinderLayerView: UIViewRepresentable {
    let display: ViewfinderDisplay

    func makeUIView(context: Context) -> UIView { display.view }
    func updateUIView(_ uiView: UIView, context: Context) {}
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

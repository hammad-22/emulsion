import EmulsionKit
import QuartzCore
import SwiftUI
import UIKit

/// The view a viewfinder's frames go straight to, without passing through SwiftUI state.
@MainActor
final class ViewfinderDisplay {
    let view: UIView
    private let picture = CALayer()
    private var zoom: LensOption?
    private static let lensDissolveDuration = 0.22

    init() {
        view = PictureView(picture: picture)
        view.backgroundColor = .black
        // Taps go to SwiftUI's gesture, which knows the picture's size.
        view.isUserInteractionEnabled = false
    }

    /// Reports which way the cameras point, seen from this view, now and on every fold until cancelled. Silent before
    /// iOS 27.1, where cameras never change direction.
    func followDirections(_ onChange: (CameraDirections) -> Void) async {
        #if DEBUG && targetEnvironment(simulator)
            if let directions = CameraScenario.launched?.directions { return onChange(directions) }
        #endif
        guard #available(iOS 27.1, *) else { return }
        let (changes, continuation) = AsyncStream.makeStream(of: CameraDirections.self, bufferingPolicy: .bufferingNewest(1))
        let observer = CameraDirectionObserver(view: view) { continuation.yield($0) }
        for await directions in changes { onChange(directions) }
        withExtendedLifetime(observer) {}
    }

    func show(_ frame: CameraModel.ViewfinderImage, isMirrored: Bool, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if animated, let zoom, let nextZoom = frame.zoom, zoom != nextZoom {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = Self.lensDissolveDuration
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            picture.add(transition, forKey: "lensDissolve")
        }
        zoom = frame.zoom
        picture.setAffineTransform(isMirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        picture.contents = frame.image
    }
}

/// Mirrors only its picture: `AVCaptureDevice.RotationCoordinator` follows the view's own layer.
private final class PictureView: UIView {
    private let picture: CALayer

    init(picture: CALayer) {
        self.picture = picture
        super.init(frame: .zero)
        picture.contentsGravity = .resizeAspect
        layer.addSublayer(picture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Created in code only") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.bounds = CGRect(origin: .zero, size: bounds.size)
        picture.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }
}

struct ViewfinderLayerView: UIViewRepresentable {
    let display: ViewfinderDisplay

    func makeUIView(context: Context) -> UIView { display.view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

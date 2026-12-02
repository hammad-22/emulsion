import EmulsionKit
import SwiftUI
import UIKit

@MainActor
final class ViewfinderDisplay {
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

struct ViewfinderLayerView: UIViewRepresentable {
    let display: ViewfinderDisplay

    func makeUIView(context: Context) -> UIView { display.view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

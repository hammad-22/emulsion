import EmulsionKit
import EmulsionUI
import SwiftUI

/// What the person being photographed sees on an open iPhone Duo's outer display: themselves, in the recipe's look, and a
/// shutter.
struct OuterDisplayView: View {
    let model: CameraModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var display = ViewfinderDisplay()
    @State private var aspectRatio: CGFloat = 3 / 4
    /// Seen from this display, not from the viewfinder's.
    @State private var directions: CameraDirections?

    var body: some View {
        ViewfinderLayerView(display: display)
            .aspectRatio(aspectRatio, contentMode: .fit)
            .accessibilityElement()
            .accessibilityLabel("Viewfinder")
            .accessibilityIdentifier(AccessibilityID.outerDisplayViewfinder)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                ShutterButton(isEnabled: model.acceptsInput, captureCount: model.captureCount) {
                    Task { await model.capture() }
                }
                .accessibilityIdentifier(AccessibilityID.outerDisplayShutter)
                .padding(.bottom, FilmLabLayout.inset)
            }
            .background(.black)
            .environment(\.colorScheme, .dark)
            .tint(.white)
            .task { display.observeDirections { directions = $0 } }
            .task { await showFrames() }
    }

    private func showFrames() async {
        for await frame in model.companionImages() {
            // Until this display reports, assume the camera points at its viewer: that is what the display is for.
            let isMirrored = directions.map(frame.isMirrored(in:)) ?? true
            display.show(frame, isMirrored: isMirrored, animated: !reduceMotion)
            let aspect = CGFloat(frame.image.width) / CGFloat(frame.image.height)
            if aspectRatio != aspect { aspectRatio = aspect }
        }
    }
}

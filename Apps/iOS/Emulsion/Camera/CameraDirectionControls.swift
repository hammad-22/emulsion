import EmulsionKit
import EmulsionUI
import SwiftUI

/// Switch Camera, and the outer-display preview while the system can show it.
struct CameraDirectionControls: View {
    let model: CameraModel

    @Environment(AppSettings.self) private var settings
    @Environment(\.isOuterDisplayAvailable) private var isOuterDisplayAvailable

    var body: some View {
        HStack {
            if isOuterDisplayAvailable { outerDisplay }
            if model.canSwitchCamera { switchCamera }
        }
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        .accessibilityShowsLargeContentViewer()
    }

    private var switchCamera: some View {
        CameraIconButton(symbol: "arrow.triangle.2.circlepath.camera") { Task { await model.switchCamera() } }
            .disabled(!model.acceptsInput)
            .accessibilityLabel("Switch Camera")
            .accessibilityValue(model.facesViewer ? "Facing you" : "Facing away")
    }

    private var outerDisplay: some View {
        let isOn = settings.showsOuterDisplayPreview
        return CameraIconButton(symbol: isOn ? "person.crop.rectangle.fill" : "person.crop.rectangle", isOn: isOn) {
            settings.showsOuterDisplayPreview.toggle()
        }
        .accessibilityLabel("Outer Display Preview")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Shows the person you're photographing the picture and a shutter button")
    }
}

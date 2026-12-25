import AppIntents
import SwiftUI
import WidgetKit

@main
struct EmulsionControls: WidgetBundle {
    var body: some Widget {
        CameraControl()
    }
}

private struct CameraControl: ControlWidget {
    /// Placed controls are stored under it: never rename.
    private static let kind = "com.hammad.emulsion.camera-control"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenCameraIntent()) {
                Label("Emulsion Camera", systemImage: "camera.aperture")
            }
        }
        .displayName("Emulsion Camera")
        .description("Opens the camera with your current recipe, even from the Lock Screen.")
    }
}

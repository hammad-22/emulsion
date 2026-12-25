import EmulsionKit
import SwiftUI

extension EnvironmentValues {
    /// Whether the system can show the camera's outer-display preview now.
    @Entry var isOuterDisplayAvailable = false
}

extension View {
    /// Offers `OuterDisplayView` to an open iPhone Duo's outer display. The system decides when to show it.
    func outerDisplayPreview(of model: CameraModel) -> some View { modifier(OuterDisplayAccessory(model: model)) }
}

private struct OuterDisplayAccessory: ViewModifier {
    let model: CameraModel

    @Environment(AppSettings.self) private var settings
    @State private var isAvailable = false

    func body(content: Content) -> some View {
        #if DEBUG && targetEnvironment(simulator)
            if CameraScenario.launched == .outerDisplay {
                content
                    .environment(\.isOuterDisplayAvailable, true)
                    .overlay(alignment: .topLeading) { standIn }
            } else {
                accessory(content)
            }
        #else
            accessory(content)
        #endif
    }

    @ViewBuilder private func accessory(_ content: Content) -> some View {
        if #available(iOS 27.1, *) {
            @Bindable var settings = settings
            content
                .environment(\.isOuterDisplayAvailable, isAvailable)
                .sceneAccessory {
                    CameraCaptureAccessory(isEnabled: $settings.showsOuterDisplayPreview) {
                        OuterDisplayView(model: model)
                    }
                    .onAvailabilityChange { isAvailable = $0 }
                }
        } else {
            content
        }
    }

    #if DEBUG && targetEnvironment(simulator)
        /// The Simulator has no camera, so the system never shows the accessory there: this insets it for checks.
        @ViewBuilder private var standIn: some View {
            if settings.showsOuterDisplayPreview {
                OuterDisplayView(model: model)
                    .frame(width: 180, height: 250)
                    .border(.white)
            }
        }
    #endif
}

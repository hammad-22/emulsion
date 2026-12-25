import EmulsionKit
import EmulsionUI
import SwiftUI

struct CaptureFormatBar: View {
    let model: CameraModel

    @Environment(AppSettings.self) private var settings
    @Environment(\.isOuterDisplayAvailable) private var isOuterDisplayAvailable

    var body: some View {
        HStack {
            if let capabilities = model.capabilities {
                #if LAB
                    LabBadge()
                    LabCaptureFormatMenu(capabilities: capabilities, flashMode: model.flashMode)
                #endif
                flash(capabilities)
                resolution(capabilities)
                if isOuterDisplayAvailable { outerDisplay }
                if model.canSwitchCamera { switchCamera }
            }
        }
        .frame(minHeight: FilmLabLayout.minimumControlHeight)
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        .accessibilityShowsLargeContentViewer()
    }

    private func flash(_ capabilities: CameraCapabilities) -> some View {
        let mode = model.flashMode
        return Button {
            model.cycleFlashMode()
        } label: {
            Image(systemName: mode.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(mode == .on ? Color.yellow : Color.primary)
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.acceptsInput || capabilities.flashModes.count < 2)
        .accessibilityLabel("Flash")
        .accessibilityValue(mode.title)
    }

    private var switchCamera: some View {
        Button {
            Task { await model.switchCamera() }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.body.weight(.semibold))
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!model.acceptsInput)
        .accessibilityLabel("Switch Camera")
        .accessibilityValue(model.facesViewer ? "Facing you" : "Facing away")
    }

    private var outerDisplay: some View {
        let isOn = settings.showsOuterDisplayPreview
        return Button {
            settings.showsOuterDisplayPreview.toggle()
        } label: {
            Image(systemName: isOn ? "person.crop.rectangle.fill" : "person.crop.rectangle")
                .font(.body.weight(.semibold))
                .foregroundStyle(isOn ? Color.yellow : Color.primary)
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Outer Display Preview")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Shows the person you're photographing the picture and a shutter button")
    }

    private func resolutionHint(supportsFull: Bool, flashMode: CameraFlashMode) -> LocalizedStringKey {
        if flashMode == .on { return "Flash On captures at 12 megapixels" }
        if !supportsFull { return "This lens captures at 12 megapixels" }
        if flashMode == .auto { return "Switches between 12 and 48 megapixels. If the flash fires, the photo can be 12 megapixels." }
        return "Switches between 12 and 48 megapixels"
    }

    private func resolution(_ capabilities: CameraCapabilities) -> some View {
        let flashMode = model.flashMode
        let shown = capabilities.resolution(for: settings.resolution, flashMode: flashMode)
        let supportsFull = capabilities.resolution(for: .full, flashMode: flashMode) == .full
        return Button {
            settings.resolution = settings.resolution == .full ? .standard : .full
        } label: {
            Text(shown.title)
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!supportsFull)
        .accessibilityLabel("Resolution")
        .accessibilityValue(shown.title)
        .accessibilityHint(resolutionHint(supportsFull: supportsFull, flashMode: flashMode))
    }
}

extension CameraFlashMode {
    fileprivate var symbol: String {
        switch self {
        case .off: "bolt.slash"
        case .on: "bolt.fill"
        case .auto: "bolt.badge.a"
        }
    }

    fileprivate var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .on: "On"
        case .auto: "Auto"
        }
    }
}

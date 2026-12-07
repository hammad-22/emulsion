import EmulsionKit
import EmulsionUI
import SwiftUI

struct CaptureFormatBar: View {
    let model: CameraModel

    @Environment(AppSettings.self) private var settings

    var body: some View {
        HStack {
            if let capabilities = model.capabilities {
                #if LAB
                    LabBadge()
                    LabCaptureFormatMenu(capabilities: capabilities, flashMode: model.flashMode)
                #endif
                flash(capabilities)
                resolution(capabilities)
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

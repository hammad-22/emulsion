#if LAB
    import EmulsionKit
    import EmulsionUI
    import SwiftUI

    /// The lab's capture format choice on the camera (MOV-189): Auto, RAW, ProRAW or Both. Choices the lens or the
    /// flash mode rule out stay listed, disabled, with the reason.
    struct LabCaptureFormatMenu: View {
        let capabilities: CameraCapabilities
        let flashMode: CameraFlashMode

        @Environment(AppSettings.self) private var settings

        var body: some View {
            Menu {
                Section("Capture Format") {
                    ForEach(CaptureFormatChoice.allCases) { choice in
                        option(choice)
                    }
                }
            } label: {
                Text(capturedTitle)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, FilmLabLayout.gap)
                    .frame(minHeight: LabBadge.height)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .frame(minHeight: FilmLabLayout.minimumControlHeight)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Capture format")
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Chooses RAW, ProRAW or both")
            .accessibilityIdentifier(AccessibilityID.labCaptureFormat)
        }

        private func option(_ choice: CaptureFormatChoice) -> some View {
            let reason = capabilities.unavailableReason(for: choice, flashMode: flashMode)
            return Toggle(
                isOn: Binding(get: { settings.captureFormat == choice }, set: { if $0 { settings.captureFormat = choice } })
            ) {
                Text(choice.title)
                Text(reason ?? description(choice))
            }
            .accessibilityLabel(choice.title)
            .accessibilityHint(reason ?? description(choice))
            .disabled(reason != nil)
        }

        private func description(_ choice: CaptureFormatChoice) -> String {
            switch choice {
            case .automatic: "\(capabilities.rawFormat.title) on this lens"
            case .proRAW: "Apple's processed RAW"
            case .bayer: "The sensor's own RAW"
            case .both: "RAW, then ProRAW, back to back"
            }
        }

        /// What the shutter captures now, after falling back where the lens lacks the choice.
        private var capturedTitle: String {
            capabilities.formats(for: settings.captureFormat, flashMode: flashMode).map(\.title).joined(separator: " + ")
        }

        private var accessibilityValue: String {
            let chosen = settings.captureFormat.title
            return chosen == capturedTitle ? chosen : "\(chosen), captures \(capturedTitle)"
        }
    }
#endif

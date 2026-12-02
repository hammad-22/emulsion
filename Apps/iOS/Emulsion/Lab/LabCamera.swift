#if LAB
    import EmulsionKit
    import EmulsionLab
    import EmulsionUI
    import SwiftUI

    extension View {
        /// The lab's camera additions (MOV-189): records how each photo was captured in the lab's sidecar, and after a
        /// shutter press that stored several formats, shows how many and the measured gap between the first and last
        /// frame. One modifier, the camera's single `#if LAB` line.
        func labCamera(_ model: CameraModel?) -> some View {
            modifier(LabCamera(model: model))
        }
    }

    private struct LabCamera: ViewModifier {
        let model: CameraModel?

        @Environment(LabSidecarStore.self) private var sidecar
        @State private var note: String?

        /// Long enough to read, short enough not to cover the next frame.
        private static let noteDuration: Duration = .seconds(4)

        func body(content: Content) -> some View {
            content
                .overlay(alignment: .top) {
                    if let note {
                        Text(note)
                            .font(.footnote.weight(.semibold))
                            .monospacedDigit()
                            .padding(.horizontal, FilmLabLayout.gap)
                            .frame(minHeight: FilmLabLayout.minimumControlHeight)
                            .glassEffect(.regular, in: .capsule)
                            .padding(.top, FilmLabLayout.minimumControlHeight * 2)
                            .transition(.opacity)
                    }
                }
                .animation(.default, value: note)
                .task(id: model == nil) {
                    model?.captureRecorder = { [sidecar] id, info in sidecar.record(info, for: id) }
                }
                .task(id: model?.lastCaptures.last?.photo.id) {
                    guard let captures = model?.lastCaptures, let text = Self.note(for: captures) else { return }
                    note = text
                    try? await Task.sleep(for: Self.noteDuration)
                    note = nil
                }
        }

        /// "2 photos · gap 0.42 s" for a stored pair ("gap unknown" when the camera's clock gave none); nil for a single
        /// frame.
        static func note(for captures: [CaptureResult]) -> String? {
            guard captures.count > 1 else { return nil }
            let gap = captures.last?.info.pair?.gapSeconds.map(LabCaptureTag.gapText) ?? "unknown"
            return "\(captures.count) photos · gap \(gap)"
        }
    }
#endif

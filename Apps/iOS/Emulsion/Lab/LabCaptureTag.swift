#if LAB
    import EmulsionKit
    import EmulsionLab
    import EmulsionUI
    import SwiftUI

    extension View {
        /// The lab's capture tag on a library cell (MOV-189): the format and size it was captured at, and its place in a
        /// pair. Nothing for a photo the lab didn't capture (imports, samples). The cell's single `#if LAB` line.
        func labCaptureTag(_ photo: PhotoRecord.ID) -> some View {
            modifier(LabCaptureTagOverlay(photo: photo))
        }
    }

    /// "RAW · 48 MP", plus "1/2" for a frame of a pair; without the size where a cell is too narrow, so the format and
    /// pair mark are never cut. The full summary for VoiceOver.
    struct LabCaptureTag: View {
        let capture: CaptureInfo

        var body: some View {
            ViewThatFits(in: .horizontal) {
                label(includingSize: true)
                label(includingSize: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(capture.summary)
        }

        private func label(includingSize: Bool) -> some View {
            Text(text(includingSize: includingSize))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white)
                .padding(.horizontal, FilmLabLayout.hairline)
                .padding(.vertical, FilmLabLayout.gridSpacing)
                // Over a thumbnail, so a plain scrim rather than glass, which belongs to controls.
                .background(.black.opacity(Self.scrimOpacity), in: .capsule)
        }

        /// Dark enough for white text on a bright photo; the viewfinder timing overlay's scrim.
        static let scrimOpacity = 0.6

        /// A pair's gap between frames, as the camera note and the panel show it.
        static func gapText(_ seconds: Double) -> String {
            "\(seconds.formatted(.number.precision(.fractionLength(2)))) s"
        }

        private func text(includingSize: Bool) -> String {
            var parts = [capture.format.title]
            if includingSize, let megapixels = capture.megapixels {
                parts.append("\(Int(megapixels.rounded(.down))) MP")
            }
            if let pair = capture.pair {
                parts.append("\(pair.index + 1)/\(pair.count)")
            }
            return parts.joined(separator: " · ")
        }
    }

    private struct LabCaptureTagOverlay: ViewModifier {
        let photo: PhotoRecord.ID

        @Environment(LabSidecarStore.self) private var sidecar

        func body(content: Content) -> some View {
            content.overlay(alignment: .bottomLeading) {
                if let capture = sidecar.data(for: photo).capture {
                    LabCaptureTag(capture: capture).padding(FilmLabLayout.hairline)
                }
            }
        }
    }
#endif

#if LAB
    import EmulsionKit
    import EmulsionLab
    import EmulsionUI
    import SwiftUI

    /// The lab's numbers over the photo (MOV-189): preview render times from Numbers › Measure preview, the last
    /// export's time and peak memory, the thermal state and the device. Previews drawn while editing aren't timed, so
    /// the preview numbers say when they were measured.
    struct LabNumbersOverlay: View {
        let measurements: LabMeasurements

        var body: some View {
            VStack(alignment: .leading, spacing: FilmLabLayout.gridSpacing) {
                Text(LabNumbers.preview(measurements))
                Text(LabNumbers.export(measurements))
                Text("\(measurements.thermalState) · \(measurements.deviceModel)")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white)
            .padding(FilmLabLayout.compact)
            // Over the photo, so a plain scrim, not glass.
            .background(.black.opacity(LabCaptureTag.scrimOpacity), in: .rect(cornerRadius: FilmLabLayout.compact))
            .padding(FilmLabLayout.inset)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.labNumbers)
            .allowsHitTesting(false)
        }
    }

    /// The numbers as text, shared by the overlay and the Numbers tab.
    @MainActor enum LabNumbers {
        static func preview(_ measurements: LabMeasurements) -> String {
            guard let last = measurements.lastPreviewMilliseconds, let mean = measurements.meanPreviewMilliseconds,
                let worst = measurements.worstPreviewMilliseconds
            else { return "Preview: not measured yet" }
            return "Preview \(ms(last)) · mean \(ms(mean)) · worst \(ms(worst)) (\(measurements.previewMilliseconds.count) renders)"
        }

        static func export(_ measurements: LabMeasurements) -> String {
            guard let export = measurements.lastExport else { return "Export: none yet" }
            let seconds = (export.durationMilliseconds / 1000).formatted(.number.precision(.fractionLength(1)))
            let peak = ByteCountFormatStyle(style: .memory).format(Int64(export.peakBytes))
            return "Export \(seconds) s · peak \(peak) · \(export.format.rawValue.uppercased())"
        }

        private static func ms(_ value: Double) -> String { "\(Int(value.rounded())) ms" }
    }
#endif

import EmulsionCore
import EmulsionKit
import SwiftUI

/// Picks another variation of what `control` adds (the light leak's shape); disabled while the control is at rest.
struct ShuffleButton: View {
    let control: AdjustmentControl
    @Binding var adjustments: Adjustments

    var body: some View {
        Button {
            adjustments = control.shuffled(adjustments)
        } label: {
            // Sized inside the label, so the whole minimum touch area is the button.
            Label("Shuffle", systemImage: "shuffle")
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .disabled(!control.canShuffle(adjustments))
        .accessibilityLabel(control.shuffleAccessibilityLabel ?? "")
        .sensoryFeedback(.selection, trigger: adjustments.lightLeakVariation)
    }
}

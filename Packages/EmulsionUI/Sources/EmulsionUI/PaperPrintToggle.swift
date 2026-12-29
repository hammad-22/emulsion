import EmulsionCore
import SwiftUI

/// Prints the negative on photo paper instead of print film.
public struct PaperPrintToggle: View {
    @Binding private var adjustments: Adjustments
    /// Counts choices made here, so the haptic follows the switch, not a look or Reset Edits.
    @State private var choices = 0

    public init(adjustments: Binding<Adjustments>) { _adjustments = adjustments }

    public var body: some View {
        Toggle(isOn: isOn) {
            Label("Paper Print", systemImage: "photo.artframe")
                .font(.subheadline.weight(.medium))
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .accessibilityLabel("Paper Print")
        .sensoryFeedback(.selection, trigger: choices)
    }

    private var isOn: Binding<Bool> {
        Binding {
            adjustments.printMaterial == .paper
        } set: {
            adjustments.printMaterial = $0 ? .paper : .film
            choices += 1
        }
    }
}

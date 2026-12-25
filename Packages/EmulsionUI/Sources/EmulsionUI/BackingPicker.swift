import EmulsionCore
import EmulsionKit
import SwiftUI

/// The film backing beside the Halation ruler: with a backing the ruler barely shows, without one lamps glow red.
struct BackingPicker: View {
    @Binding var adjustments: Adjustments

    var body: some View {
        Menu {
            Picker("Film Backing", selection: $adjustments.hasAntihalationBacking) {
                Text(title(hasBacking: true)).tag(true)
                Text(title(hasBacking: false)).tag(false)
            }
        } label: {
            Label(title(hasBacking: hasBacking), systemImage: hasBacking ? "square.3.layers.3d.bottom.filled" : "square.3.layers.3d.slash")
                .font(.subheadline.weight(.medium))
                .frame(minWidth: FilmLabLayout.minimumControlHeight, minHeight: FilmLabLayout.minimumControlHeight)
                .contentShape(.rect)
        }
        .accessibilityLabel("Film Backing")
        .accessibilityValue(title(hasBacking: hasBacking))
        .sensoryFeedback(.selection, trigger: hasBacking)
    }

    private var hasBacking: Bool { adjustments.hasAntihalationBacking }

    private func title(hasBacking: Bool) -> LocalizedStringKey { hasBacking ? "Anti-Halation" : "No Backing" }
}

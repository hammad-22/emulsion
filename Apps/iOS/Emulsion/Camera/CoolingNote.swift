import EmulsionUI
import SwiftUI

struct CoolingNote: View {
    private static let message: LocalizedStringKey = "Preview slowed while iPhone cools"
    private static let symbol = "thermometer.medium"

    var body: some View {
        // One text, because a separate symbol stays in the element tree under its system name even when hidden.
        Text("\(Image(systemName: Self.symbol)) \(Text(Self.message))")
            .accessibilityLabel(Self.message)
            .accessibilityShowsLargeContentViewer { Label(Self.message, systemImage: Self.symbol) }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, FilmLabLayout.gap)
            .padding(.vertical, FilmLabLayout.compact)
            .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
    }
}

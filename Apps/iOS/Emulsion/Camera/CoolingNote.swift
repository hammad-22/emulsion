import EmulsionUI
import SwiftUI

struct CoolingNote: View {
    private static let message: LocalizedStringKey = "Preview slowed while iPhone cools"
    private static let symbol = "thermometer.medium"

    var body: some View {
        Label(Self.message, systemImage: Self.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, FilmLabLayout.gap)
            .padding(.vertical, FilmLabLayout.compact)
            .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.message)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityShowsLargeContentViewer { Label(Self.message, systemImage: Self.symbol) }
    }
}

import EmulsionUI
import SwiftUI

struct CoolingNote: View {
    private static let message: LocalizedStringKey = "Preview slowed while iPhone cools"

    var body: some View {
        Label(Self.message, systemImage: "thermometer.medium")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, FilmLabLayout.gap)
            .padding(.vertical, FilmLabLayout.compact)
            .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
            .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.message)
            .accessibilityAddTraits(.isStaticText)
    }
}

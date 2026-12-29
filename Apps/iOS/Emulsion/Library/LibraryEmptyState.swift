import EmulsionUI
import SwiftUI

struct LibraryEmptyState: View {
    @Binding var error: String?

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric private var buttonWidth: CGFloat = 260

    var body: some View {
        ScrollView {
            VStack(spacing: FilmLabLayout.generous) {
                VStack(spacing: FilmLabLayout.gap) {
                    Text("No Photos")
                        .font(.largeTitle.weight(.semibold))
                    Text("Import a photo to develop it as a film negative and print.")
                }
                .multilineTextAlignment(.center)
                PhotoImportButton(offersFiles: true, fillsWidth: true) { error = $0.localizedDescription }
                    .buttonStyle(.glassProminent)
                    .tint(.primary)
                    .foregroundStyle(colorScheme == .dark ? .black : .white)
                    .labelStyle(.titleAndIcon)
                    .controlSize(.large)
                    .frame(maxWidth: buttonWidth)
            }
            .padding(FilmLabLayout.generous)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}

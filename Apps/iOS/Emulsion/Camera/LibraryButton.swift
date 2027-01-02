import EmulsionKit
import EmulsionUI
import SwiftUI

struct LibraryButton: View {
    let photo: PhotoRecord?
    /// Photos taken but not in the library yet.
    let savingCount: Int
    let transition: Namespace.ID
    let action: () -> Void

    static let transitionID = "library"
    static let size: CGFloat = 56
    private static let corner: CGFloat = 12

    @Environment(PhotoStore.self) private var store

    var body: some View {
        Button(action: action) {
            Group {
                if let photo {
                    PhotoThumbnail(url: store.url(for: photo), adjustments: photo.adjustments)
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .glassEffect(.regular, in: .rect(cornerRadius: Self.corner))
                }
            }
            .frame(width: Self.size, height: Self.size)
            .clipShape(.rect(cornerRadius: Self.corner))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if savingCount > 0 {
                SavingBadge(count: savingCount)
                    .transition(.opacity)
            }
        }
        .animation(.default, value: savingCount)
        .matchedTransitionSource(id: Self.transitionID, in: transition)
        .accessibilityLabel("Library")
        .accessibilityValue(savingCount > 0 ? Text("Saving \(savingCount)") : Text(verbatim: ""))
    }
}

private struct SavingBadge: View {
    let count: Int

    /// Centers the badge on the button's corner.
    private static let offset: CGFloat = 8

    var body: some View {
        Text(count, format: .number)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(count)))
            .foregroundStyle(.black)
            .padding(.horizontal, FilmLabLayout.compact)
            .padding(.vertical, FilmLabLayout.hairline)
            .background(.white, in: .capsule)
            .offset(x: Self.offset, y: -Self.offset)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

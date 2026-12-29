import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

/// Every look, printed from this photo: point at one to preview it in the viewer, click to apply it.
struct LookShelf: View {
    let session: EditSession
    @Binding var audition: Audition?
    @Environment(RecipeStore.self) private var store

    private enum Layout {
        static let swatch = CGSize(width: 84, height: 58)
        static let corner: CGFloat = 5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Looks").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(CuratedLooks.recipes + store.recipes) { swatch($0) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.previewScope, nil)
        .onDisappear { audition = nil }
    }

    /// The look as its swatch prints it: at the as-shot white balance, so dragging Temperature renders only the viewer, and
    /// without the clipped-highlight estimate, whose full-size measurement belongs to the viewer (`RenderService` keeps one).
    private func print(_ recipe: Recipe) -> Adjustments {
        var print = recipe.adjustments
        print.seed = session.adjustments.seed
        print.framing = session.adjustments.framing
        print.highlightEnergyStops = 0
        return print
    }

    private func swatch(_ recipe: Recipe) -> some View {
        let edit = recipe.applying(to: session.adjustments)
        let isApplied = edit == session.adjustments
        return Button {
            session.apply(recipe)
            audition = nil
        } label: {
            VStack(spacing: 4) {
                RenderedPhoto(url: session.url, adjustments: print(recipe), contentMode: .fill)
                    .frame(width: Layout.swatch.width, height: Layout.swatch.height)
                    .clipShape(.rect(cornerRadius: Layout.corner))
                    .overlay {
                        RoundedRectangle(cornerRadius: Layout.corner).strokeBorder(isApplied ? Color.printAmber : .clear, lineWidth: 2)
                    }
                Text(recipe.name).font(.caption).lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                    .foregroundStyle(isApplied ? Color.printAmber : .secondary)
            }
            .frame(width: Layout.swatch.width)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recipe.name)
        .accessibilityAddTraits(isApplied ? .isSelected : [])
        .onHover { hovering in
            if hovering, !isApplied {
                audition = Audition(name: recipe.name, adjustments: edit)
            } else if audition?.name == recipe.name {
                audition = nil
            }
        }
    }
}

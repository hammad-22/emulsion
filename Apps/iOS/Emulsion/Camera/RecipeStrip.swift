import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct RecipeStrip: View {
    let recipes: [Recipe]
    let selection: Recipe
    let select: (Recipe) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let previewURL = PhotoStore.sampleURLs.first { $0.deletingPathExtension().lastPathComponent == "Dusk" }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
                }
                .scrollIndicators(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .clipShape(.rect(cornerRadius: FilmLabLayout.gap))
                .onAppear {
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { proxy.scrollTo(selection.id, anchor: .center) }
                }
                .onChange(of: selection.id) { _, id in
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .padding(FilmLabLayout.compact)
        .background(.regularMaterial, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
        .sensoryFeedback(.selection, trigger: selection.id)
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recipes")
    }

    private var chips: some View {
        ForEach(recipes) { recipe in
            RecipeChip(recipe: recipe, previewURL: Self.previewURL, isSelected: recipe.id == selection.id) {
                select(recipe)
            }
            .id(recipe.id)
        }
    }
}

import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct RecipeStrip: View {
    let model: CameraModel
    let recipes: [Recipe]
    let selection: Recipe
    let select: (Recipe) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previews: [Recipe.ID: CGImage] = [:]
    @State private var visibleIDs: Set<Recipe.ID> = []

    private static let minimumVisibleFraction = 0.05

    private var visibleRecipes: [Recipe] { recipes.filter { visibleIDs.contains($0.id) } }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
                .task(id: model.status == .running ? recipes : []) { await showLivePreviews(for: recipes) }
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
                        .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .onScrollTargetVisibilityChange(idType: Recipe.ID.self, threshold: Self.minimumVisibleFraction) { visibleIDs = Set($0) }
                .task(id: model.status == .running ? visibleRecipes : []) { await showLivePreviews(for: visibleRecipes) }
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
            RecipeChip(recipe: recipe, previewImage: previews[recipe.id], isSelected: recipe.id == selection.id) {
                select(recipe)
            }
            .id(recipe.id)
        }
    }

    private func showLivePreviews(for recipes: [Recipe]) async {
        guard model.status == .running, !recipes.isEmpty, !Task.isCancelled else { return }
        for await batch in model.recipePreviews(for: recipes) {
            guard !Task.isCancelled else { break }
            previews = batch
        }
    }
}

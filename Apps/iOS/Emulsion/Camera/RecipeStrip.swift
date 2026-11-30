import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

struct RecipeStrip: View {
    let model: CameraModel
    let recipes: [Recipe]
    let selection: Recipe
    let axis: Axis
    let select: (Recipe) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previews: [Recipe.ID: CGImage] = [:]
    @State private var visibleIDs: Set<Recipe.ID> = []
    @State private var initialWaitExpired = false

    private static let minimumVisibleFraction = 0.05
    private static let initialPreviewTimeout: Duration = .milliseconds(750)

    private var showsCards: Bool { !previews.isEmpty || initialWaitExpired }

    private var visibleRecipes: [Recipe] { recipes.filter { visibleIDs.contains($0.id) } }

    var body: some View {
        Group {
            if axis == .vertical {
                scrollingStrip
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
                        .task(id: model.status == .running ? recipes : []) { await showLivePreviews(for: recipes) }
                    scrollingStrip
                }
            }
        }
        .padding(FilmLabLayout.compact)
        .background(.regularMaterial, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
        .sensoryFeedback(.selection, trigger: selection.id)
        .dynamicTypeSize(...FilmLabLayout.largestCameraTextSize)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recipes")
        .accessibilityHidden(!showsCards)
        .allowsHitTesting(showsCards)
        .opacity(showsCards ? 1 : 0)
        .animation(reduceMotion ? nil : FilmLabLayout.cameraControlFade, value: showsCards)
        .task {
            try? await Task.sleep(for: Self.initialPreviewTimeout)
            if !Task.isCancelled { initialWaitExpired = true }
        }
    }

    private var scrollingStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(axis == .vertical ? .vertical : .horizontal) {
                scrollingChips
            }
            .scrollIndicators(.hidden)
            .onScrollTargetVisibilityChange(idType: Recipe.ID.self, threshold: Self.minimumVisibleFraction) { visibleIDs = Set($0) }
            .task(id: model.status == .running ? visibleRecipes : []) { await showLivePreviews(for: visibleRecipes) }
            .fixedSize(horizontal: false, vertical: axis == .horizontal)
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

    @ViewBuilder private var scrollingChips: some View {
        if axis == .vertical {
            LazyVStack(spacing: FilmLabLayout.compact) { chips }
                .scrollTargetLayout()
        } else {
            LazyHStack(alignment: .top, spacing: FilmLabLayout.compact) { chips }
                .scrollTargetLayout()
        }
    }

    private var chips: some View {
        ForEach(recipes) { recipe in
            RecipeChip(recipe: recipe, previewImage: previews[recipe.id], isSelected: recipe.id == selection.id, scrollAxis: axis) {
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

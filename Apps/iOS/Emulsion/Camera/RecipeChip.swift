import EmulsionCore
import EmulsionUI
import SwiftUI

struct RecipeChip: View {
    let recipe: Recipe
    let previewImage: CGImage?
    let isSelected: Bool
    let scrollAxis: Axis
    let action: () -> Void

    @ScaledMetric private var preferredWidth = 92.0

    var body: some View {
        Button(action: action) {
            let width = min(preferredWidth, 128)
            VStack(spacing: FilmLabLayout.hairline) {
                preview
                    .frame(width: width, height: width)
                    .clipped()
                    .mask { visiblePreviewMask }
                Text(recipe.name)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: width)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(recipe.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Text(recipe.name) }
    }

    private var preview: some View {
        Rectangle()
            .fill(.clear)
            .overlay {
                if let previewImage {
                    Image(decorative: previewImage, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.8))
                        .padding(FilmLabLayout.hairline)
                        .accessibilityHidden(true)
                }
            }
    }

    private var visiblePreviewMask: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            let visible = proxy.bounds(of: .scrollView(axis: scrollAxis)).map { bounds.intersection($0) } ?? bounds
            if !visible.isEmpty {
                let radius = min(FilmLabLayout.gap, min(visible.width, visible.height) / 2)
                Path(roundedRect: visible, cornerRadius: radius, style: .continuous)
                    .fill(.white)
            }
        }
    }
}

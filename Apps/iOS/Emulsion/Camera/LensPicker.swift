import EmulsionKit
import EmulsionUI
import SwiftUI

struct LensPicker: View {
    let capabilities: CameraCapabilities
    let axis: Axis
    let select: (LensOption) async -> Void

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragOffset: CGFloat?
    @State private var requestedLens: LensOption?
    @State private var keepsGlassVisible = false
    @State private var interaction = 0

    @ScaledMetric private var buttonSize = FilmLabLayout.minimumControlHeight

    private var selectedIndex: Int? {
        capabilities.lenses.firstIndex {
            $0.lens == capabilities.lens && $0.zoomFactor == capabilities.zoomFactor
        }
    }

    private static let glassLinger: Duration = .milliseconds(650)
    private static let labelShadowRadius: CGFloat = 2

    private var showsGlass: Bool { keepsGlassVisible || dragOffset != nil || requestedLens != nil }
    private var step: CGFloat { buttonSize + FilmLabLayout.hairline }
    private var direction: CGFloat { axis == .horizontal && layoutDirection == .rightToLeft ? -1 : 1 }

    var body: some View {
        ZStack(alignment: axis == .vertical ? .top : .leading) {
            if let index = requestedLens.flatMap({ capabilities.lenses.firstIndex(of: $0) }) ?? selectedIndex {
                let offset = position(from: index, translation: (requestedLens == nil ? dragOffset : nil) ?? 0) * step * direction
                Circle()
                    .fill(.white.opacity(FilmLabLayout.selectedFill))
                    .frame(width: buttonSize, height: buttonSize)
                    .offset(x: axis == .horizontal ? offset : 0, y: axis == .vertical ? offset : 0)
                    .animation(dragOffset == nil && !reduceMotion ? FilmLabLayout.cameraControlFade : nil, value: index)
                    .animation(reduceMotion ? nil : FilmLabLayout.cameraControlFade, value: dragOffset == nil)
                    .opacity(showsGlass ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            let layout =
                axis == .vertical
                ? AnyLayout(VStackLayout(spacing: FilmLabLayout.hairline))
                : AnyLayout(HStackLayout(spacing: FilmLabLayout.hairline))
            layout {
                ForEach(capabilities.lenses) { option in
                    lensButton(option, isSelected: option.lens == capabilities.lens && option.zoomFactor == capabilities.zoomFactor)
                }
            }
        }
        .padding(FilmLabLayout.hairline)
        .background {
            if showsGlass {
                Color.clear
                    .glassEffect(.regular, in: .capsule)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(FilmLabLayout.cameraControlFade, value: showsGlass)
        .disabled(requestedLens != nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
        .task(id: interaction) {
            guard keepsGlassVisible else { return }
            try? await Task.sleep(for: Self.glassLinger)
            if !Task.isCancelled { keepsGlassVisible = false }
        }
    }

    private func lensButton(_ option: LensOption, isSelected: Bool) -> some View {
        Button {
            request(option)
        } label: {
            Text(option.title(isSelected: isSelected))
                .font(isSelected ? .footnote.weight(.bold) : .caption.weight(.semibold))
                .monospacedDigit()
                .shadow(color: .black, radius: Self.labelShadowRadius)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: buttonSize, height: buttonSize)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .highPriorityGesture(drag, isEnabled: isSelected && capabilities.lenses.count > 1)
        .accessibilityLabel(option.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Text(option.accessibilityLabel)
        }
    }

    private var drag: some Gesture {
        DragGesture()
            .updating($dragOffset) { value, offset, transaction in
                guard let distance = axis.cameraDragDistance(value.translation) else { return }
                transaction.animation = nil
                offset = distance
            }
            .onEnded { value in
                guard let index = selectedIndex, let distance = axis.cameraDragDistance(value.translation) else { return }
                let next = Int(position(from: index, translation: distance).rounded())
                if next != index { request(capabilities.lenses[next]) }
            }
    }

    private func position(from index: Int, translation: CGFloat) -> CGFloat {
        min(max(CGFloat(index) + translation * direction / step, 0), CGFloat(capabilities.lenses.count - 1))
    }

    private func request(_ option: LensOption) {
        guard requestedLens == nil else { return }
        keepsGlassVisible = true
        interaction += 1
        guard option != selectedIndex.map({ capabilities.lenses[$0] }) else { return }
        requestedLens = option
        Task {
            await select(option)
            requestedLens = nil
        }
    }
}

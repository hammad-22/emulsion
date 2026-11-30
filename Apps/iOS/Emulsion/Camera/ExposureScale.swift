import EmulsionUI
import SwiftUI

struct ExposureScale: View {
    let control: ExposureControl
    let stops: [Double]
    let index: Int
    let tickOffset: CGFloat
    let isAutomatic: Bool
    let change: (Double) -> Void

    static let stopSpacing: CGFloat = 28
    private static let visibleStops = -4...4
    private static let tickWidth: CGFloat = 1
    private static let centerTickHeight: CGFloat = 15
    private static let sideTickHeight: CGFloat = 7

    var body: some View {
        VStack(spacing: FilmLabLayout.hairline) {
            value.font(.subheadline.weight(.semibold)).monospacedDigit()
            ZStack(alignment: .bottom) {
                HStack(spacing: 0) {
                    ForEach(Self.visibleStops, id: \.self) { distance in
                        Rectangle()
                            .fill(stops.indices.contains(index + distance) ? Color.secondary : Color.clear)
                            .frame(width: Self.tickWidth, height: Self.sideTickHeight)
                            .frame(width: Self.stopSpacing)
                    }
                }
                .offset(x: tickOffset)
                Rectangle()
                    .fill(.yellow)
                    .frame(width: Self.tickWidth, height: Self.centerTickHeight)
            }
        }
        .frame(maxWidth: .infinity, minHeight: FilmLabLayout.minimumControlHeight)
        .clipped()
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.exposureScale)
        .accessibilityLabel(control.title)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            let next: Int
            switch direction {
            case .increment: next = index + 1
            case .decrement: next = index - 1
            @unknown default: return
            }
            if stops.indices.contains(next) { change(stops[next]) }
        }
    }

    private var value: Text { isAutomatic ? Text("Auto") : Text(control.formatted(stops[index])) }

}

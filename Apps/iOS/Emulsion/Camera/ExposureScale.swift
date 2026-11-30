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
    private static let tickWidth: CGFloat = 1.5
    private static let centerTickHeight: CGFloat = 20
    private static let majorTickHeight: CGFloat = 14
    private static let minorTickHeight: CGFloat = 8
    private static let majorTickInterval = 4

    var body: some View {
        VStack(spacing: FilmLabLayout.hairline) {
            Text(control.title).font(.caption.weight(.medium))
            value.font(.title2.weight(.medium)).monospacedDigit()
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Self.visibleStops, id: \.self) { distance in
                        let stop = index + distance
                        let isMajor = stop.isMultiple(of: Self.majorTickInterval)
                        Capsule()
                            .fill(.white.opacity(isMajor ? 0.75 : 0.48))
                            .frame(width: Self.tickWidth, height: isMajor ? Self.majorTickHeight : Self.minorTickHeight)
                            .frame(width: Self.stopSpacing)
                            .opacity(stops.indices.contains(stop) ? 1 : 0)
                    }
                }
                .offset(x: tickOffset)
                .mask {
                    LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .leading, endPoint: .trailing)
                }
                Capsule()
                    .fill(.yellow)
                    .frame(width: 2, height: Self.centerTickHeight)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: FilmLabLayout.minimumControlHeight)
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

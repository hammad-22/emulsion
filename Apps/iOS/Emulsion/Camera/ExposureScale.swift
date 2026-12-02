import EmulsionUI
import SwiftUI

struct ExposureScale: View {
    let control: ExposureControl
    let axis: Axis
    let stops: [Double]
    let index: Int
    let tickOffset: CGFloat
    let isAutomatic: Bool
    let automaticValue: Double?
    let change: (Double) -> Void

    static let stopSpacing: CGFloat = 28
    private static let horizontalStops = -4...4
    private static let verticalStops = -6...6
    private static let verticalRulerLength = stopSpacing * 11
    private static let tickWidth: CGFloat = 1.5
    private static let centerTickHeight: CGFloat = 20
    private static let majorTickHeight: CGFloat = 14
    private static let minorTickHeight: CGFloat = 8
    private static let majorTickInterval = 4

    var body: some View {
        VStack(spacing: FilmLabLayout.hairline) {
            Text(control.title).font(.caption.weight(.medium))
            value.font(.title2.weight(.medium)).monospacedDigit()
            ruler
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: FilmLabLayout.minimumControlHeight)
        .clipped()
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier(AccessibilityID.exposureScale)
        .accessibilityLabel(control.title)
        .accessibilityValue(isAutomatic && automaticValue != nil ? Text("Auto, \(value)") : value)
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

    private var ruler: some View {
        let vertical = axis == .vertical
        let layout =
            vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 0))
        return ZStack(alignment: vertical ? .leading : .bottom) {
            layout {
                ForEach(vertical ? Self.verticalStops : Self.horizontalStops, id: \.self) { distance in
                    let stop = index + distance
                    let isMajor = stop.isMultiple(of: Self.majorTickInterval)
                    tick(
                        length: isMajor ? Self.majorTickHeight : Self.minorTickHeight, thickness: Self.tickWidth,
                        color: .white.opacity(isMajor ? 0.75 : 0.48)
                    )
                    .frame(width: vertical ? nil : Self.stopSpacing, height: vertical ? Self.stopSpacing : nil)
                    .opacity(stops.indices.contains(stop) ? 1 : 0)
                }
            }
            .offset(x: vertical ? 0 : tickOffset, y: vertical ? tickOffset : 0)
            .frame(height: vertical ? Self.verticalRulerLength : nil)
            .mask {
                LinearGradient(
                    colors: [.clear, .black, .black, .clear],
                    startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
            }
            tick(length: Self.centerTickHeight, thickness: 2, color: .yellow)
        }
        .frame(height: vertical ? Self.verticalRulerLength : nil)
        .clipped()
    }

    private func tick(length: CGFloat, thickness: CGFloat, color: Color) -> some View {
        Capsule()
            .fill(color)
            .frame(width: axis == .vertical ? length : thickness, height: axis == .vertical ? thickness : length)
    }

    private var value: Text {
        if isAutomatic {
            if let automaticValue { return Text(control.formatted(automaticValue)) }
            return Text("Auto")
        }
        return Text(control.formatted(stops[index]))
    }

}

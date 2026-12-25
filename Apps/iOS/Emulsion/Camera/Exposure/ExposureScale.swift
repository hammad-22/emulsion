import EmulsionUI
import SwiftUI

struct ExposureScale: View {
    let control: ExposureControl
    let axis: Axis
    let isCompactVertical: Bool
    let verticalRulerLength: CGFloat
    let stops: [Double]
    let index: Int
    let tickOffset: CGFloat
    let isAutomatic: Bool
    let automaticValue: Double?
    let change: (Double) -> Void

    static let stopSpacing: CGFloat = 28
    static let compactStopSpacing: CGFloat = 14
    private static let compactRulerLength: CGFloat = 72
    private static let horizontalStops = -4...4
    private static let verticalStops = -6...6
    static let fullRulerLength = stopSpacing * 11
    /// Fits below the fold of a half-open iPhone Duo at the default text size, so opening the ruler doesn't make the controls scroll.
    static let shortRulerLength = stopSpacing * 5
    private static let tickWidth: CGFloat = 1.5
    private static let centerTickHeight: CGFloat = 20
    private static let majorTickHeight: CGFloat = 14
    private static let minorTickHeight: CGFloat = 8
    private static let majorTickInterval = 4

    var body: some View {
        let layout =
            isCompactVertical
            ? AnyLayout(HStackLayout(spacing: FilmLabLayout.inset))
            : AnyLayout(VStackLayout(spacing: FilmLabLayout.hairline))
        layout {
            if isCompactVertical {
                VStack(spacing: FilmLabLayout.hairline) { readout }
            } else {
                readout
            }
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

    @ViewBuilder private var readout: some View {
        Text(control.title).font(.caption.weight(.medium))
        value.font(.title2.weight(.medium)).monospacedDigit()
    }

    private var ruler: some View {
        let vertical = axis == .vertical
        let spacing = isCompactVertical ? Self.compactStopSpacing : Self.stopSpacing
        let length = isCompactVertical ? Self.compactRulerLength : verticalRulerLength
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
                    .frame(width: vertical ? nil : spacing, height: vertical ? spacing : nil)
                    .opacity(stops.indices.contains(stop) ? 1 : 0)
                }
            }
            .offset(x: vertical ? 0 : tickOffset, y: vertical ? tickOffset : 0)
            .frame(height: vertical ? length : nil)
            .mask {
                LinearGradient(
                    colors: [.clear, .black, .black, .clear],
                    startPoint: vertical ? .top : .leading, endPoint: vertical ? .bottom : .trailing)
            }
            tick(length: Self.centerTickHeight, thickness: 2, color: .yellow)
        }
        .frame(height: vertical ? length : nil)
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

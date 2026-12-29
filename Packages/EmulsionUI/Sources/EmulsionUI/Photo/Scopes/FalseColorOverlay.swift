import EmulsionKit
import SwiftUI

/// Covers the photo its `previewScope` shows with the same frame painted by brightness. Show a `FalseColorKey` with it.
public struct FalseColorOverlay: View {
    @Environment(\.previewScope) private var scope
    @State private var painted = FrameReading<CGImage>()

    public init() {}

    public var body: some View {
        ZStack {
            if let image = painted.value {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .task(id: scope?.image) {
            await painted.update(scope?.image) { try await ScopeMeter.shared.falseColor($0) }
        }
    }
}

/// The colors of false color and their stops. Narrows to fit half of a split viewer.
public struct FalseColorKey: View {
    private static let gap: CGFloat = 2

    public init() {}

    public var body: some View {
        ViewThatFits(in: .horizontal) {
            key(swatchWidth: 30) { $0.label }
            // One letter fits where the word for white doesn't.
            key(swatchWidth: 13) { $0 == FalseColorZone.all.last ? String($0.label.prefix(1)) : $0.label }
        }
        .font(.system(size: 9, design: .monospaced)).foregroundStyle(.white)
        .background(.black.opacity(0.75), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("False color key: stops from 18% gray, from violet for black through green for middle gray to red for white")
    }

    private func key(swatchWidth: CGFloat, label: @escaping (FalseColorZone) -> String) -> some View {
        let count = CGFloat(FalseColorZone.all.count)
        return VStack(spacing: 4) {
            HStack(spacing: Self.gap) {
                ForEach(FalseColorZone.all, id: \.label) { zone in
                    VStack(spacing: 2) {
                        Rectangle().fill(Color(.sRGB, red: zone.red, green: zone.green, blue: zone.blue)).frame(height: 8)
                        Text(label(zone)).fixedSize()
                    }.frame(width: swatchWidth)
                }
            }
            Text("Stops from 18% gray, as displayed").lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: count * swatchWidth + (count - 1) * Self.gap)
        }
        .padding(8)
    }
}

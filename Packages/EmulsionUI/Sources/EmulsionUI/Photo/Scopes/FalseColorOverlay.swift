import EmulsionKit
import SwiftUI

/// Covers the photo its `previewScope` shows with the same frame painted by brightness, and a key to the colors.
public struct FalseColorOverlay: View {
    @Environment(\.previewScope) private var scope
    @State private var painted = FrameReading<CGImage>()

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottom) {
            if let image = painted.value {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            FalseColorKey().padding(10)
        }
        .allowsHitTesting(false)
        .task(id: scope?.image) {
            await painted.update(scope?.image) { try await ScopeMeter.shared.falseColor($0) }
        }
    }
}

struct FalseColorKey: View {
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(FalseColorZone.all, id: \.label) { zone in
                    VStack(spacing: 2) {
                        Rectangle().fill(Color(.sRGB, red: zone.red, green: zone.green, blue: zone.blue)).frame(height: 8)
                        Text(zone.label).lineLimit(1).fixedSize()
                    }.frame(width: 30)
                }
            }
            Text("Stops from 18% gray, as displayed")
        }
        .font(.system(size: 9, design: .monospaced)).foregroundStyle(.white)
        .padding(8).background(.black.opacity(0.75), in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("False color key: stops from 18% gray, from violet for black through green for middle gray to red for white")
    }
}

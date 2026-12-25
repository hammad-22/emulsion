import EmulsionKit
import SwiftUI

/// Channel histogram of the frame its `previewScope` shows: a preview scope, not a measurement of the full-size export.
public struct HistogramView: View {
    @Environment(\.previewScope) private var scope
    @State private var channel = -1
    @State private var sample: Int?
    private let colors = [Color(red: 1, green: 0.27, blue: 0.25), Color.mint, Color(red: 0.29, green: 0.54, blue: 1)]

    public init() {}

    public var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Histogram").font(.headline)
                Spacer()
                ForEach(-1...2, id: \.self) { index in
                    Button {
                        channel = index
                    } label: {
                        Text(["RGB", "R", "G", "B"][index + 1])
                            .font(.system(.caption, design: .monospaced, weight: .semibold))
                            .foregroundStyle(index < 0 ? .white : colors[index])
                            .padding(.horizontal, 7).frame(height: 20)
                            .background(.white.opacity(index == channel ? 0.16 : 0), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == channel ? .isSelected : [])
                }
            }
            GeometryReader { proxy in
                Canvas { context, size in
                    for i in 1...3 {
                        let x = size.width * CGFloat(i) / 4
                        context.fill(Path(CGRect(x: x, y: 0, width: 0.5, height: size.height)), with: .color(.white.opacity(0.15)))
                    }
                    guard let histogram = scope?.histogram else { return }
                    let peak = Double(max(1, histogram.channels.compactMap { $0.max() }.max() ?? 1))
                    context.blendMode = .screen
                    for (index, bins) in histogram.channels.enumerated() where channel == -1 || channel == index {
                        var line = Path()
                        for (bin, count) in bins.enumerated() {
                            let point = CGPoint(
                                x: size.width * Double(bin) / Double(bins.count - 1),
                                y: size.height * (1 - sqrt(Double(count) / peak)))
                            if bin == 0 { line.move(to: point) } else { line.addLine(to: point) }
                        }
                        context.stroke(line, with: .color(colors[index]), lineWidth: 1)
                        line.addLine(to: CGPoint(x: size.width, y: size.height))
                        line.addLine(to: CGPoint(x: 0, y: size.height))
                        context.fill(line, with: .color(colors[index].opacity(0.56)))
                    }
                    if let sample {
                        context.fill(
                            Path(CGRect(x: size.width * Double(sample) / 255, y: 0, width: 1, height: size.height)),
                            with: .color(.white))
                    }
                }
                .onContinuousHover { phase in
                    if case .active(let point) = phase, proxy.size.width > 0 {
                        sample = max(0, min(255, Int((point.x * 255 / proxy.size.width).rounded())))
                    } else {
                        sample = nil
                    }
                }
            }
            .frame(height: 84).padding(6)
            .background(Color(white: 0.068), in: .rect(cornerRadius: 9))
            .overlay { if scope?.image != nil && scope?.histogram == nil { Text("Preview unavailable") } }
            .accessibilityLabel("Preview histogram")
            .help("sRGB preview · Hover for counts at a level · Square-root scale")
            HStack {
                if let sample, let histogram = scope?.histogram {
                    Text("Level \(sample)")
                    Spacer()
                    ForEach(0..<3, id: \.self) { i in
                        Text(histogram.channels[i][sample], format: .number).foregroundStyle(colors[i])
                    }
                } else {
                    Text("0")
                    Spacer()
                    Text("sRGB").tracking(1)
                    Spacer()
                    Text("255")
                }
            }.font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
        }
    }
}

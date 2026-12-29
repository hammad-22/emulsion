import EmulsionKit
import SwiftUI

/// The histogram or one of the video scopes, for the frame its `previewScope` shows.
public struct ScopePanel: View {
    @Binding private var panel: ScopeDisplay.Panel

    public init(panel: Binding<ScopeDisplay.Panel>) { _panel = panel }

    public var body: some View {
        VStack(spacing: 10) {
            Picker("Scope", selection: $panel) {
                ForEach(ScopeDisplay.Panel.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            if let kind = panel.kind {
                TraceScope(kind: kind).id(kind)
            } else {
                HistogramView()
            }
        }
    }
}

extension Color {
    fileprivate static let scopeBackground = Color(white: 0.068)
}

extension View {
    /// The dark plate every scope is drawn on, the histogram included.
    func scopeBackground() -> some View {
        padding(6).background(Color.scopeBackground, in: .rect(cornerRadius: 9))
    }
}

private struct TraceScope: View {
    let kind: ScopeKind
    @Environment(\.previewScope) private var scope
    @State private var traces = FrameReading<[CGImage]>()

    var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let plots = plotAreas(in: size)
                // Screen needs something under it, or the traces' black shows.
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.scopeBackground))
                context.blendMode = .screen
                for (trace, area) in zip(traces.value ?? [], plots) {
                    context.draw(Image(decorative: trace, scale: 1), in: area)
                }
                context.blendMode = .normal
                if kind == .vectorscope {
                    VectorscopeGraticule.draw(in: &context, area: plots[0])
                } else {
                    LevelGraticule.draw(in: &context, size: size, dividers: plots.dropFirst().map(\.minX))
                }
            }
            .frame(height: kind == .vectorscope ? 200 : 128).scopeBackground()
            .overlay { if traces.failed { Text("Scope unavailable") } }
            .accessibilityElement().accessibilityLabel(accessibilityLabel).accessibilityAddTraits(.isImage)
            .help(help)
            Text(caption).font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
        }
        .task(id: scope?.image) {
            await traces.update(scope?.image) { frame in
                try await ScopeMeter.shared.traces(of: frame, as: kind)
            }
        }
    }

    private func plotAreas(in size: CGSize) -> [CGRect] {
        switch kind {
        case .waveform: return [CGRect(origin: .zero, size: size)]
        case .parade:
            let gap = 4.0
            let width = (size.width - 2 * gap) / 3
            return (0..<3).map { CGRect(x: Double($0) * (width + gap), y: 0, width: width, height: size.height) }
        case .vectorscope:
            let side = min(size.width, size.height)
            return [CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)]
        }
    }

    private var accessibilityLabel: LocalizedStringKey {
        switch kind {
        case .waveform: "Preview waveform"
        case .parade: "Preview RGB parade"
        case .vectorscope: "Preview vectorscope"
        }
    }

    private var caption: LocalizedStringKey {
        switch kind {
        case .waveform: "Luma · % of sRGB"
        case .parade: "R  G  B · % of sRGB"
        case .vectorscope: "Rec. 709 Cb, Cr · Boxes at 75%"
        }
    }

    private var help: LocalizedStringKey {
        switch kind {
        case .waveform: "Brightness from left to right across the photo, as displayed"
        case .parade: "Red, green and blue from left to right across the photo, as displayed"
        case .vectorscope: "Hue around the circle, saturation outward from the center, as displayed"
        }
    }
}

private enum LevelGraticule {
    static func draw(in context: inout GraphicsContext, size: CGSize, dividers: [CGFloat]) {
        for percent in stride(from: 0, through: 100, by: 25) {
            let y = size.height * (1 - Double(percent) / 100)
            context.fill(
                Path(CGRect(x: 0, y: min(y, size.height - 0.5), width: size.width, height: 0.5)), with: .color(.white.opacity(0.22)))
            context.draw(
                Text(percent, format: .number).font(.system(size: 8, design: .monospaced)).foregroundStyle(.white.opacity(0.6)),
                at: CGPoint(x: 1, y: y), anchor: percent == 100 ? .topLeading : .bottomLeading)
        }
        for x in dividers {
            context.fill(Path(CGRect(x: x - 2.5, y: 0, width: 0.5, height: size.height)), with: .color(.white.opacity(0.3)))
        }
    }
}

private enum VectorscopeGraticule {
    /// The six colors of 75% bars, where a vectorscope's target boxes conventionally sit.
    private static let targets: [(name: String, red: Double, green: Double, blue: Double)] = [
        ("R", 0.75, 0, 0), ("Yl", 0.75, 0.75, 0), ("G", 0, 0.75, 0), ("Cy", 0, 0.75, 0.75), ("B", 0, 0, 0.75), ("Mg", 0.75, 0, 0.75),
    ]
    private static let boxSide = 9.0

    static func draw(in context: inout GraphicsContext, area: CGRect) {
        let line = GraphicsContext.Shading.color(.white.opacity(0.22))
        let neutral = point(cb: Double(ScopeMeter.neutralChroma), cr: Double(ScopeMeter.neutralChroma), in: area)
        context.fill(Path(CGRect(x: area.minX, y: neutral.y, width: area.width, height: 0.5)), with: line)
        context.fill(Path(CGRect(x: neutral.x, y: area.minY, width: 0.5, height: area.height)), with: line)
        context.stroke(Path(ellipseIn: area.insetBy(dx: 0.5, dy: 0.5)), with: line, lineWidth: 0.5)
        for target in targets {
            let chroma = ScopeMeter.chroma(red: target.red, green: target.green, blue: target.blue)
            let center = point(cb: chroma.cb, cr: chroma.cr, in: area)
            let box = CGRect(x: center.x - boxSide / 2, y: center.y - boxSide / 2, width: boxSide, height: boxSide)
            context.stroke(Path(box), with: .color(.white.opacity(0.55)), lineWidth: 0.5)
            context.draw(
                Text(target.name).font(.system(size: 8, design: .monospaced)).foregroundStyle(.white.opacity(0.7)),
                at: CGPoint(x: center.x + (center.x < neutral.x ? -11 : 11), y: center.y))
        }
    }

    /// The middle of a code's cell.
    private static func point(cb: Double, cr: Double, in area: CGRect) -> CGPoint {
        let levels = Double(ScopeDensity.levels)
        return CGPoint(x: area.minX + area.width * (cb + 0.5) / levels, y: area.maxY - area.height * (cr + 0.5) / levels)
    }
}

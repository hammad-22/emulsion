import EmulsionCore
import EmulsionKit
import EmulsionUI
import SwiftUI

/// Pointer interactions use the displayed frame, including its letterboxing at the current zoom.
struct ViewerTools: ViewModifier {
    let scope: PreviewScope
    let session: EditSession
    let original: Bool
    let loupe: Bool
    @State private var cursor: CGPoint?
    @State private var initialExposure: Double?
    /// Resets on a cancelled drag too, which never reaches `onEnded`.
    @GestureState private var isDragging = false

    func body(content: Content) -> some View {
        content
            .environment(\.previewScope, scope)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, loupe { cursor = point } else { cursor = nil }
            }
            .overlay {
                if loupe, let cursor, let image = scope.image {
                    Loupe(image: image, cursor: cursor).allowsHitTesting(false).accessibilityHidden(true)
                }
                if initialExposure != nil {
                    Text("Exposure  \(session.adjustments.exposure, format: .number.precision(.fractionLength(2))) EV")
                        .monospacedDigit().padding(10).glassEffect().allowsHitTesting(false)
                }
            }
            .gesture(exposureDrag, isEnabled: !original)
            .onChange(of: isDragging) { _, isDragging in
                if !isDragging { initialExposure = nil }
            }
            .help(original ? "Press L for the loupe" : "Press L for the loupe · Option-drag horizontally for exposure")
    }

    private var exposureDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .modifiers(.option)
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                let start = initialExposure ?? session.adjustments.exposure
                initialExposure = start
                let range = Adjustments.exposureRange
                let pointsPerStop = 120.0
                session.adjustments.exposure = min(range.upperBound, max(range.lowerBound, start + value.translation.width / pointsPerStop))
            }
    }
}

private struct Loupe: View {
    let image: CGImage
    let cursor: CGPoint
    @State private var color: PreviewColor?

    private struct Sample: Equatable {
        let image: CGImage
        let point: CGPoint
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let fit = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
            let width = CGFloat(image.width) * fit
            let height = CGFloat(image.height) * fit
            let photo = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
            let radius = min(100, min(size.width, size.height) / 2)
            let magnification = 3.0
            if photo.contains(cursor) {
                let sample = Sample(image: image, point: CGPoint(x: (cursor.x - photo.minX) / fit, y: (cursor.y - photo.minY) / fit))
                Canvas { context, _ in
                    context.draw(
                        Image(decorative: image, scale: 1),
                        in: CGRect(
                            x: radius - (cursor.x - photo.minX) * magnification,
                            y: radius - (cursor.y - photo.minY) * magnification,
                            width: width * magnification, height: height * magnification))
                }
                .frame(width: 2 * radius, height: 2 * radius)
                .background(.black).clipShape(.circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 2) }
                .overlay {
                    Circle().stroke(.white, lineWidth: 1).frame(width: 8, height: 8).shadow(radius: 1)
                }
                .overlay(alignment: .bottom) {
                    if let color {
                        Text("R \(color.red)  G \(color.green)  B \(color.blue)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .padding(6).foregroundStyle(.white).background(.black.opacity(0.75), in: .capsule).padding(.bottom, 20)
                    }
                }
                .task(id: sample) {
                    let reading = await PreviewColor.sample(sample.image, at: sample.point)
                    if !Task.isCancelled { color = reading }
                }
                .shadow(radius: 8)
                .position(
                    x: min(max(cursor.x, radius), size.width - radius),
                    y: min(max(cursor.y, radius), size.height - radius))
            }
        }
    }
}

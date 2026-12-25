import SwiftUI

#if DEBUG
    extension View {
        /// Outlines the active fold and camera regions, so checks can see what sits under them.
        @ViewBuilder func reservedRegionOutlines() -> some View {
            if #available(iOS 27.1, *), LaunchArgument.isPresent(LaunchArgument.reservedRegions) {
                overlay { ReservedRegionOverlay() }
            } else {
                self
            }
        }
    }

    @available(iOS 27.1, *)
    private struct ReservedRegionOverlay: View {
        var body: some View {
            GeometryReader { geometry in
                outlines(
                    geometry.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed).map(\.frame), .red,
                    AccessibilityID.foldRegion)
                outlines(
                    geometry.reservedRegions(kind: .occlusion, layoutDirectionBehavior: .fixed).map(\.frame), .yellow,
                    AccessibilityID.cutoutRegion)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }

        private func outlines(_ frames: [CGRect], _ color: Color, _ identifier: String) -> some View {
            ForEach(frames.indices, id: \.self) { index in
                Rectangle()
                    .strokeBorder(color, lineWidth: 2)
                    .frame(width: frames[index].width, height: frames[index].height)
                    .accessibilityElement()
                    .accessibilityIdentifier(identifier)
                    .position(x: frames[index].midX, y: frames[index].midY)
            }
        }
    }
#endif

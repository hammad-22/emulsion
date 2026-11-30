import SwiftUI

struct ShutterButton: View {
    let isEnabled: Bool
    let captureCount: Int
    let action: () -> Void

    /// Artistic: near the system Camera's shutter, well above the 44 pt minimum target.
    static let diameter: CGFloat = 76
    private static let centerDiameter: CGFloat = 50
    private static let centerOpacity = 0.63
    private static let glassTintOpacity = 0.22

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(.white.opacity(Self.centerOpacity))
                .frame(width: Self.centerDiameter, height: Self.centerDiameter)
        }
        .buttonStyle(.glass(.regular.tint(.white.opacity(Self.glassTintOpacity))))
        .buttonBorderShape(.circle)
        .frame(width: Self.diameter, height: Self.diameter)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel("Take Photo")
        .sensoryFeedback(.impact(flexibility: .rigid), trigger: captureCount)
    }
}

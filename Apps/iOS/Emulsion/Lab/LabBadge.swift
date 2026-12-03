#if LAB
    import EmulsionUI
    import SwiftUI

    /// Tells the lab build apart from the normal app on the camera screen (MOV-179).
    struct LabBadge: View {
        /// The lab's camera capsules: shorter than the bar's 44 pt buttons, so they read as tags.
        static let height: CGFloat = 34

        var body: some View {
            Text("LAB")
                .font(.caption.weight(.bold))
                .padding(.horizontal, FilmLabLayout.gap)
                .frame(minHeight: Self.height)
                .glassEffect(.regular, in: .capsule)
                .accessibilityLabel("Lab build")
                .accessibilityIdentifier(AccessibilityID.labBadge)
        }
    }
#endif

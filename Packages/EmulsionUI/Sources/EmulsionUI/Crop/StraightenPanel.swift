import EmulsionKit
import SwiftUI

/// The straighten ruler on its glass.
public struct StraightenPanel: View {
    @Binding private var draft: CropDraft
    private let axis: Axis

    public init(draft: Binding<CropDraft>, axis: Axis = .horizontal) {
        _draft = draft
        self.axis = axis
    }

    public var body: some View {
        AdjustmentRuler(control: StraightenControl(), adjustments: $draft, axis: axis)
            .padding(axis == .horizontal ? FilmLabLayout.inset : FilmLabLayout.compact)
            .glassEffect(.regular, in: .rect(cornerRadius: FilmLabLayout.panelCorner))
    }
}

import EmulsionKit
import SwiftUI

/// The crop's shape, and whether it lies or stands.
public struct CropShapeMenu: View {
    @Binding private var draft: CropDraft

    private let showsTitle: Bool

    /// `showsTitle` names the shape in place of the icon; a vertical bar has no room for a name.
    public init(draft: Binding<CropDraft>, showsTitle: Bool = true) {
        _draft = draft
        self.showsTitle = showsTitle
    }

    public var body: some View {
        Menu {
            Picker("Shape", selection: Binding(get: { draft.shape }, set: { draft.choose($0) })) {
                ForEach(CropShape.allCases) { Text($0.title).accessibilityLabel($0.accessibilityLabel).tag($0) }
            }
            .pickerStyle(.inline)
            Button("Turn Shape", systemImage: "rectangle.portrait.rotate") { draft.turnShape() }
                .disabled(!draft.canTurnShape)
        } label: {
            // Labelled here: a toolbar takes its item's label from the menu's label.
            Group {
                if showsTitle {
                    HStack(spacing: FilmLabLayout.hairline) {
                        Text(draft.shape.title)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                } else {
                    Image(systemName: "aspectratio")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shape")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Shape")
        .accessibilityValue(draft.shape.accessibilityLabel)
    }
}

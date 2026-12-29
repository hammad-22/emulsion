import EmulsionCore
import EmulsionKit
import SwiftUI

/// Names a roll on a contact sheet: when it was started, the looks its frames wear and how many there are.
public struct RollHeader: View {
    private let roll: PhotoRoll
    @Environment(RecipeStore.self) private var recipes

    public init(roll: PhotoRoll) {
        self.roll = roll
    }

    public var body: some View {
        VStack(alignment: .leading) {
            Text(roll.started, format: .dateTime.day().month(.wide).year())
                .font(.headline)
            details
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, FilmLabLayout.space)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var details: Text {
        let frames = Text("^[\(roll.frames.count) frame](inflect: true)")
        guard !lookNames.isEmpty else { return frames }
        return Text("\(lookNames, format: .list(type: .and, width: .narrow)) · \(frames)")
    }

    private var lookNames: [String] {
        roll.looks(among: CuratedLooks.recipes + recipes.recipes).map(\.name)
    }
}

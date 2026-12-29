import EmulsionKit
import EmulsionUI
import SwiftUI

@main
struct EmulsionApp: App {
    @State private var store = PhotoStore()
    @State private var recipes = RecipeStore()

    private let initialSize = CGSize(width: 1380, height: 860)

    var body: some Scene {
        Window("Emulsion", id: "library") {
            LibraryScreen()
                .libraryErrorAlert(store)
                .environment(store)
                .environment(recipes)
        }
        .defaultSize(width: initialSize.width, height: initialSize.height)
        .commands {
            LibraryCommands()
            AcknowledgmentsCommand()
        }
        Window("Acknowledgments", id: AcknowledgmentsCommand.windowID) {
            AcknowledgmentsView()
        }
        .defaultSize(width: 520, height: 600)
        .commandsRemoved()
        .restorationBehavior(.disabled)
    }
}

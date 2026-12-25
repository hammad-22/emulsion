import SwiftUI

/// What the menu bar can do in the window now; nil actions are dimmed.
struct LibraryActions {
    let importFiles: (() -> Void)?
    var showLibrary: (() -> Void)?
    var export: ((PhotoExport) -> Void)?
    var exportForGrading: ((PhotoExport) -> Void)?
    var saveToPhotos: (() -> Void)?
    var selectAll: (() -> Void)?
    var delete: (() -> Void)?
}

extension FocusedValues {
    @Entry var libraryActions: LibraryActions?
}

struct LibraryCommands: Commands {
    @FocusedValue(\.libraryActions) private var actions

    var body: some Commands {
        CommandGroup(replacing: .importExport) {
            item("Import Files…", actions?.importFiles).keyboardShortcut("i")
            Divider()
            item("Export JPEG…", actions?.export.map { export in { export(.jpeg) } }).keyboardShortcut("e")
            item("Export HEIC…", actions?.export.map { export in { export(.heic) } }).keyboardShortcut("e", modifiers: [.shift, .command])
            item("Export Negative (DPX)…", actions?.exportForGrading.map { export in { export(.negative) } })
            item("Export Print LUT…", actions?.exportForGrading.map { export in { export(.printLUT) } })
            item("Save to Photos", actions?.saveToPhotos).keyboardShortcut("s", modifiers: [.shift, .command])
        }
        CommandMenu("Photo") {
            item("Show Library", actions?.showLibrary).keyboardShortcut("1")
            item("Select All Photos", actions?.selectAll).keyboardShortcut("a", modifiers: [.option, .command])
            Divider()
            item("Delete…", actions?.delete.map { delete in { deleteUnlessTyping(delete) } }).keyboardShortcut(.delete)
        }
    }

    /// Command-Delete in a text field clears the line to its start, as everywhere on the Mac.
    private func deleteUnlessTyping(_ delete: () -> Void) {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView { text.deleteToBeginningOfLine(nil) } else { delete() }
    }

    private func item(_ title: LocalizedStringKey, _ action: (() -> Void)?) -> some View {
        Button(title) { action?() }.disabled(action == nil)
    }
}

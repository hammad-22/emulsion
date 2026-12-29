import EmulsionCore
import Foundation

/// The looks as LUTs for a grading application, one per camera input and display output, with a README
/// (MOV-46; docs/ENGINE.md, "Look packages").
package struct LookPackage {
    package let looks: [Recipe]
    package let inputs: [InputColorSpace]
    /// Points per axis.
    package let size: Int

    package static let defaultSize = 65
    package static let sizes = [33, 65]
    static let folderName = "Emulsion Looks"
    static let readmeName = "README.txt"

    /// Film looks only: a digicam look has no pointwise form that resembles it.
    package init(
        looks: [Recipe] = CuratedLooks.recipes, inputs: [InputColorSpace] = InputColorSpace.lookLUTInputs, size: Int = defaultSize
    ) {
        self.looks = looks.filter { $0.adjustments.process == .film }
        self.inputs = inputs
        self.size = size
    }

    struct Entry {
        let look: Recipe
        let input: InputColorSpace
        let output: LookLUTOutput
        var title: String { "\(look.name) - \(input.title) to \(output.title)" }
        /// Path in the package: a folder per output, then per input, as grading applications list folders as menus.
        var path: String {
            [output.title, input.title, look.name].map(LookPackage.fileName).joined(separator: "/") + ".cube"
        }
    }

    var entries: [Entry] {
        LookLUTOutput.allCases.flatMap { output in inputs.flatMap { input in looks.map { Entry(look: $0, input: input, output: output) } } }
    }

    static func fileName(_ title: String) -> String {
        title.replacingOccurrences(of: " / ", with: " ").replacingOccurrences(of: "/", with: "-")
    }

    /// Writes the package as a new folder in `directory` and returns it. Fails if the folder exists. The folder gets its
    /// name only once it is complete, so an interrupted run can't pass for a package.
    @discardableResult
    package func write(to directory: URL, renderer: Renderer) throws -> URL {
        let files = FileManager.default
        let root = directory.appending(path: Self.folderName, directoryHint: .isDirectory)
        guard !files.fileExists(atPath: root.path(percentEncoded: false)) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: root.path(percentEncoded: false)])
        }
        let partial = directory.appending(path: ".\(Self.folderName)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            for entry in entries {
                let url = partial.appending(path: entry.path)
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let lut = try renderer.lookLUT(
                    entry.look.adjustments, title: entry.title, from: entry.input, to: entry.output, size: size)
                try Data(lut.text.utf8).write(to: url)
            }
            try Data(readme.utf8).write(to: partial.appending(path: Self.readmeName))
            try files.moveItem(at: partial, to: root)
        } catch {
            try? files.removeItem(at: partial)
            throw error
        }
        return root
    }
}

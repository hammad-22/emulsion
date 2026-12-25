import Foundation

/// The looks as LUTs for a grading application, one per camera input and display output, with a README
/// (MOV-46; docs/ENGINE.md, "Look packages").
package struct LookPackage {
    package let looks: [Recipe]
    package let inputs: [InputColorSpace]
    package let outputs: [LookLUTOutput]
    /// Points per axis.
    package let size: Int

    package static let defaultSize = 33
    package static let sizes = [33, 65]
    static let folderName = "Emulsion Looks"
    static let readmeName = "README.txt"

    /// Film looks only: a digicam look has no pointwise form that resembles it.
    package init(
        looks: [Recipe] = CuratedLooks.recipes, inputs: [InputColorSpace] = InputColorSpace.lookLUTInputs,
        outputs: [LookLUTOutput] = LookLUTOutput.allCases, size: Int = defaultSize
    ) {
        self.looks = looks.filter { $0.adjustments.process == .film }
        self.inputs = inputs
        self.outputs = outputs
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
        outputs.flatMap { output in inputs.flatMap { input in looks.map { Entry(look: $0, input: input, output: output) } } }
    }

    static func fileName(_ title: String) -> String {
        title.replacingOccurrences(of: " / ", with: " ").replacingOccurrences(of: "/", with: "-")
    }

    /// Writes the package as a new folder in `directory` and returns it. Fails if the folder exists.
    @discardableResult
    package func write(to directory: URL, renderer: Renderer) throws -> URL {
        let root = directory.appending(path: Self.folderName, directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        for entry in entries {
            let url = root.appending(path: entry.path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let lut = try renderer.lookLUT(
                entry.look.adjustments, title: entry.title, from: entry.input, to: entry.output, size: size)
            try Data(lut.text.utf8).write(to: url)
        }
        try Data(readme.utf8).write(to: root.appending(path: Self.readmeName))
        return root
    }
}

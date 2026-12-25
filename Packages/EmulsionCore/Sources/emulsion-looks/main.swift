import EmulsionCore
import EmulsionLooks
import Foundation

let usage = "usage: emulsion-looks --out <dir> [--size \(LookPackage.sizes.map(String.init).joined(separator: "|"))]\n"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(message.utf8))
    exit(1)
}

var output: URL?
var size = LookPackage.defaultSize
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let option = arguments.removeFirst()
    guard !arguments.isEmpty else { fail(usage) }
    let value = arguments.removeFirst()
    switch option {
    case "--out": output = URL(filePath: value, directoryHint: .isDirectory)
    case "--size":
        guard let points = Int(value), LookPackage.sizes.contains(points) else { fail(usage) }
        size = points
    default: fail(usage)
    }
}
guard let output else { fail(usage) }
do {
    let folder = try LookPackage(size: size).write(to: output, renderer: Renderer())
    print("Wrote \(folder.path(percentEncoded: false))")
} catch {
    fail("\(error.localizedDescription)\n")
}

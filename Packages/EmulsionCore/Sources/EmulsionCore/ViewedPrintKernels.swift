import CoreImage
import Foundation
import Synchronization

/// The printing kernels with the viewing stage (docs/ENGINE.md, "Viewing"), in a metallib of their own that is read on
/// first use: no bundled stock needs them, and they would slow every renderer's start by about 7 ms (measured on a Mac).
final class ViewedPrintKernels: Sendable {
    private struct Loaded {
        var library: Data?
        var kernels: [String: CIColorKernel] = [:]
    }
    private let loaded = Mutex(Loaded())

    func printing(on medium: FilmModel.Medium, viewing unviewed: PrintKernels) throws -> PrintKernels {
        try PrintKernels(medium, viewing: unviewed, load: load)
    }

    func monochromePrint() throws -> (halated: CIColorKernel, plain: CIColorKernel) {
        (try load("monochromeSystemViewed"), try load("monochromeSystemPlainViewed"))
    }

    private func load(_ name: String) throws -> CIColorKernel {
        try loaded.withLock { loaded in
            if let kernel = loaded.kernels[name] { return kernel }
            let library = try loaded.library ?? Kernels.library(named: "EmulsionViewed")
            let kernel = try CIColorKernel(functionName: name, fromMetalLibraryData: library)
            loaded.library = library
            loaded.kernels[name] = kernel
            return kernel
        }
    }
}

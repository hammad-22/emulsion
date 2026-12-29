import CoreImage
import Foundation
import Synchronization

/// The printing kernels with the viewing stage (docs/ENGINE.md, "Viewing"), loaded on first use: no bundled stock needs
/// them, and they would add about 5 ms to every renderer's start (measured on a Mac).
final class ViewedPrintKernels: Sendable {
    private let library: Data
    private let color = Mutex<[FilmModel.Medium: PrintKernels]>([:])
    private let monochrome = Mutex<(halated: CIColorKernel, plain: CIColorKernel)?>(nil)

    init(library: Data) { self.library = library }

    func printing(on medium: FilmModel.Medium) throws -> PrintKernels {
        try color.withLock { loaded in
            if let kernels = loaded[medium] { return kernels }
            let kernels = try PrintKernels(medium, viewed: true, load: load)
            loaded[medium] = kernels
            return kernels
        }
    }

    func monochromePrint() throws -> (halated: CIColorKernel, plain: CIColorKernel) {
        try monochrome.withLock { loaded in
            if let loaded { return loaded }
            let kernels = (halated: try load("monochromeSystemViewed"), plain: try load("monochromeSystemPlainViewed"))
            loaded = kernels
            return kernels
        }
    }

    private func load(_ name: String) throws -> CIColorKernel { try CIColorKernel(functionName: name, fromMetalLibraryData: library) }
}

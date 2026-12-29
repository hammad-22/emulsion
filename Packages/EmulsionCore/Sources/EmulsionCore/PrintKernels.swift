import CoreImage

/// The kernels that contain the print stage, compiled once each for print film, photo paper and slide film, and again
/// for each with its viewing (docs/ENGINE.md, "Reflection print", "Slide film" and "Viewing").
struct PrintKernels {
    // Named exactly like the Metal functions in Emulsion.ci.metal, before the suffix.
    let filmSystem, filmSystemPlain, filmSystemRelative, filmSystemRelativePlain, filmSystemRelativeLeaked: CIColorKernel
    let displayToScene: CIColorKernel
    /// nil for slide film, which has no negative to print.
    let cineonToPrint: CIColorKernel?

    /// With `unviewed`, the kernels' copies that add the viewing. A scene estimate leaves it out (`FilmModel.neutralPrint`),
    /// so they share `displayToScene`.
    init(_ medium: FilmModel.Medium, viewing unviewed: PrintKernels? = nil, load: (String) throws -> CIColorKernel) throws {
        let suffix = medium.kernelSuffix + (unviewed == nil ? "" : "Viewed")
        filmSystem = try load("filmSystem" + suffix)
        filmSystemPlain = try load("filmSystemPlain" + suffix)
        filmSystemRelative = try load("filmSystemRelative" + suffix)
        filmSystemRelativePlain = try load("filmSystemRelativePlain" + suffix)
        filmSystemRelativeLeaked = try load("filmSystemRelativeLeaked" + suffix)
        displayToScene = try unviewed?.displayToScene ?? load("displayToScene" + suffix)
        cineonToPrint = medium == .slide ? nil : try load("cineonToPrint" + suffix)
    }
}

extension FilmModel.Medium {
    fileprivate var kernelSuffix: String {
        switch self {
        case .film: ""
        case .paper: "Paper"
        case .slide: "Slide"
        case .silverPaper: preconditionFailure("black-and-white film has its own kernels")
        }
    }
}

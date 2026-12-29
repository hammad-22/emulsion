import CoreImage

/// The kernels that contain the print stage, compiled once each for print film, photo paper and slide film
/// (docs/ENGINE.md, "Reflection print" and "Slide film").
struct PrintKernels {
    // Named exactly like the Metal functions in Emulsion.ci.metal, before the suffix.
    let filmSystem, filmSystemPlain, filmSystemRelative, filmSystemRelativePlain, filmSystemRelativeLeaked: CIColorKernel
    let displayToScene: CIColorKernel
    /// nil for slide film, which has no negative to print.
    let cineonToPrint: CIColorKernel?

    init(_ medium: FilmModel.Medium, load: (String) throws -> CIColorKernel) throws {
        let suffix = medium.kernelSuffix
        filmSystem = try load("filmSystem" + suffix)
        filmSystemPlain = try load("filmSystemPlain" + suffix)
        filmSystemRelative = try load("filmSystemRelative" + suffix)
        filmSystemRelativePlain = try load("filmSystemRelativePlain" + suffix)
        filmSystemRelativeLeaked = try load("filmSystemRelativeLeaked" + suffix)
        displayToScene = try load("displayToScene" + suffix)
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

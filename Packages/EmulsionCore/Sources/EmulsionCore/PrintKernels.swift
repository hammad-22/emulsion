import CoreImage

/// The kernels that contain the print stage, compiled once for print film and once for photo paper (docs/ENGINE.md,
/// "Reflection print").
struct PrintKernels {
    // Named exactly like the Metal functions in Emulsion.ci.metal, before the suffix.
    let filmSystem, filmSystemPlain, filmSystemRelative, filmSystemRelativePlain, filmSystemRelativeLeaked: CIColorKernel
    let displayToScene, cineonToPrint: CIColorKernel

    init(suffix: String, load: (String) throws -> CIColorKernel) throws {
        filmSystem = try load("filmSystem" + suffix)
        filmSystemPlain = try load("filmSystemPlain" + suffix)
        filmSystemRelative = try load("filmSystemRelative" + suffix)
        filmSystemRelativePlain = try load("filmSystemRelativePlain" + suffix)
        filmSystemRelativeLeaked = try load("filmSystemRelativeLeaked" + suffix)
        displayToScene = try load("displayToScene" + suffix)
        cineonToPrint = try load("cineonToPrint" + suffix)
    }
}

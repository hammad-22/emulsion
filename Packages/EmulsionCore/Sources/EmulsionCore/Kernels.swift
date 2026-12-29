import CoreImage
import Foundation

/// Precompiled Core Image Metal kernels of the film process (see EmulsionCore/Kernels/Emulsion.ci.metal
/// and Tools/build-kernels.sh).
struct Kernels {
    // Named exactly like the Metal functions in Emulsion.ci.metal.
    let negativeToCineon, inputTransform, ycbcrInputTransform: CIColorKernel
    let halationSource, highlightClippedLight, highlightSurroundSource, halationSourceClipped: CIColorKernel
    let monochromePrint, viewedMonochromePrint: (halated: CIColorKernel, plain: CIColorKernel)
    let printGrain, printGrainLab, printGrainPreview, labDifference, scanToning, colorMixer, clippedLightMixed, lightLeak, lightnessGuide,
        localTone: CIColorKernel
    let highlightMeasureWeights, highlightEnergyCells, highlightAddedLight, highlightTrueLight, halationSourceLowerBound: CIColorKernel
    let mirroredEdges: CIWarpKernel
    let gaussianPass, halationTentAverage, halationConvolution, highlightCellTent: CIKernel

    private let filmPrint, paperPrint, slideFilm: PrintKernels
    private let viewedFilmPrint, viewedPaperPrint, viewedSlideFilm: PrintKernels

    init(library data: Data) throws {
        func load(_ name: String) throws -> CIColorKernel { try CIColorKernel(functionName: name, fromMetalLibraryData: data) }
        filmPrint = try PrintKernels(.film, load: load)
        paperPrint = try PrintKernels(.paper, load: load)
        slideFilm = try PrintKernels(.slide, load: load)
        viewedFilmPrint = try PrintKernels(.film, viewed: true, load: load)
        viewedPaperPrint = try PrintKernels(.paper, viewed: true, load: load)
        viewedSlideFilm = try PrintKernels(.slide, viewed: true, load: load)
        negativeToCineon = try load("negativeToCineon")
        inputTransform = try load("inputTransform")
        ycbcrInputTransform = try load("ycbcrInputTransform")
        halationSource = try load("halationSource")
        highlightClippedLight = try load("highlightClippedLight")
        highlightSurroundSource = try load("highlightSurroundSource")
        halationSourceClipped = try load("halationSourceClipped")
        monochromePrint = (try load("monochromeSystem"), try load("monochromeSystemPlain"))
        viewedMonochromePrint = (try load("monochromeSystemViewed"), try load("monochromeSystemPlainViewed"))
        printGrain = try load("printGrain")
        printGrainLab = try load("printGrainLab")
        printGrainPreview = try load("printGrainPreview")
        labDifference = try load("labDifference")
        scanToning = try load("scanToning")
        colorMixer = try load("colorMixer")
        clippedLightMixed = try load("clippedLightMixed")
        lightLeak = try load("lightLeak")
        lightnessGuide = try load("lightnessGuide")
        localTone = try load("localTone")
        highlightMeasureWeights = try load("highlightMeasureWeights")
        highlightEnergyCells = try load("highlightEnergyCells")
        highlightAddedLight = try load("highlightAddedLight")
        highlightTrueLight = try load("highlightTrueLight")
        halationSourceLowerBound = try load("halationSourceLowerBound")
        mirroredEdges = try CIWarpKernel(functionName: "mirroredEdges", fromMetalLibraryData: data)
        gaussianPass = try CIKernel(functionName: "gaussianPass", fromMetalLibraryData: data)
        halationTentAverage = try CIKernel(functionName: "halationTentAverage", fromMetalLibraryData: data)
        halationConvolution = try CIKernel(functionName: "halationConvolution", fromMetalLibraryData: data)
        highlightCellTent = try CIKernel(functionName: "highlightCellTent", fromMetalLibraryData: data)
    }

    /// The metallib holding every process's kernels, for this platform.
    static func library() throws -> Data {
        #if os(macOS)
            let platform = "macosx"
        #elseif targetEnvironment(simulator)
            let platform = "iphonesimulator"
        #else
            let platform = "iphoneos"
        #endif
        guard let url = Bundle.module.url(forResource: "Emulsion-\(platform)", withExtension: "metallib") else {
            throw EmulsionError.kernelsMissing
        }
        return try Data(contentsOf: url)
    }

    /// The kernels that print on `model`'s print film or photo paper, or show its slide: the `Viewed` copies only where its
    /// viewing changes the picture, so every other render stays bit-identical. Black-and-white film prints with
    /// `monochromePrint` instead.
    func printing(on model: FilmModel) -> PrintKernels {
        let viewed = !model.viewing.changesNothing
        return switch model.medium {
        case .film: viewed ? viewedFilmPrint : filmPrint
        case .paper: viewed ? viewedPaperPrint : paperPrint
        case .slide: viewed ? viewedSlideFilm : slideFilm
        case .silverPaper: preconditionFailure("black-and-white film prints with Kernels.monochromePrint")
        }
    }

    func run(_ kernel: CIColorKernel, _ extent: CGRect, _ arguments: [Any]) throws -> CIImage {
        guard let image = kernel.apply(extent: extent, arguments: arguments) else { throw EmulsionError.renderFailed }
        return image
    }

    /// Below this σ (pixels) blurs use the exact `gaussianPass`: CIGaussianBlur's width is 0.9–1.2% off at 1.9–2.5 px (measured).
    static let exactBlurPixels = 4.0

    /// Pixels `gaussianPass` reads on each side for a Gaussian of `sigma` pixels.
    static func gaussianRadius(sigma: Double) -> Double { (4 * sigma).rounded(.up) }

    /// `image` blurred by a Gaussian of `sigma` pixels: below `exactBlurPixels` with the exact
    /// separable kernel `gaussianPass`, above with Core Image's.
    func gaussianBlur(_ image: CIImage, sigma: Double) throws -> CIImage {
        guard sigma < Self.exactBlurPixels else { return image.applyingGaussianBlur(sigma: sigma) }
        let radius = Self.gaussianRadius(sigma: sigma)
        func pass(_ input: CIImage, _ step: CIVector) throws -> CIImage {
            guard
                let output = gaussianPass.apply(
                    extent: input.extent, roiCallback: { _, rect in rect.insetBy(dx: -radius * step.x, dy: -radius * step.y) },
                    arguments: [input, step, sigma])
            else { throw EmulsionError.renderFailed }
            return output
        }
        return try pass(pass(image, CIVector(x: 1, y: 0)), CIVector(x: 0, y: 1))
    }
}

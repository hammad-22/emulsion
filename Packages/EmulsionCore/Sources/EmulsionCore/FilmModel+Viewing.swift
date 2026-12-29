import simd

extension FilmStock.Viewing {
    /// The frame mean of pictures it isn't measured on: a typical film's average screen luminance is a tenth of the open
    /// gate's (SMPTE ST 196:2003, Annex A.4).
    static let nominalFrameMean = 0.1

    var changesNothing: Bool { self == FilmStock.Viewing() }

    /// Stray light over a frame of mean luminance `frameMean`, as a share of white.
    func flare(frameMean: Double = nominalFrameMean) -> Double { flareAmbient + flareSceneMean * frameMean }
}

extension FilmModel {
    /// The luminance surround adaptation starts from, so its power stays finite at black (the kernel's `viewedLuminanceFloor`).
    static let viewedLuminanceFloor = 1e-7

    /// The light of a print or slide (display-linear P3, white 1) as it is looked at (kernel `viewed`). Adaptation scales
    /// luminance alone, which keeps the colors' ratios, and comes before the flare, which it would multiply in the blacks.
    /// Dividing by 1 + flare keeps white at 1.
    func viewed(_ light: SIMD3<Double>) -> SIMD3<Double> {
        guard !viewing.changesNothing else { return light }
        let luminance = max(dot(light, Self.p3Luminance), Self.viewedLuminanceFloor)
        let flare = viewing.flare()
        return (light * pow(luminance, viewing.surroundGamma - 1) + flare) / (1 + flare)
    }

    /// This film looked at under `viewing`. The print and its timing don't change.
    func viewed(under viewing: FilmStock.Viewing) -> FilmModel {
        var model = self
        model.viewing = viewing
        return model
    }

    /// This film with its flare fixed to a frame of mean luminance `frameMean`.
    func viewed(atFrameMean frameMean: Double) -> FilmModel {
        viewed(
            under: FilmStock.Viewing(flareAmbient: viewing.flare(frameMean: frameMean), surroundGamma: viewing.surroundGamma))
    }
}

import CoreImage

/// The clipped light and surround brightness the clipped-highlight estimate reads, at one image's size.
struct ClippedHighlights {
    let light: CIImage
    var surround: CIImage
    /// A preview's full-size clipped light (`ClippedLight`), which `light` was averaged down from; nil at full size.
    var fullSizeLight: CIImage? = nil
    /// The edit's mixer, applied where the light joins the glow (`Kernels.estimatedHalationSource`), never to what decides
    /// where, or how softly, it clipped.
    var colorMixer = ColorMixer()
}

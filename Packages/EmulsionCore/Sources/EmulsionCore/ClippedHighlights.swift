import CoreImage

/// The clipped light and surround brightness the clipped-highlight estimate reads, at one image's size.
struct ClippedHighlights {
    let light: CIImage
    let surround: CIImage
    /// The frame's mean brightness relative to the clip, a constant image (the bright-scene gate).
    let frameKey: CIImage
}

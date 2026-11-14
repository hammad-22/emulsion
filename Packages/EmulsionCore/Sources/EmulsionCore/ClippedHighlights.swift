import CoreImage

/// What the clipped-highlight estimate reads from an image, at that image's size (`Adjustments.highlightEnergyStops`,
/// MOV-148): the clipped light (`Halation.clippedLight`, taken at the input's full resolution and resized with the
/// image) and the surround brightness (`Kernels.surroundBrightness`). A materialized `Negative` carries them: lazily
/// from its own buffer (`Renderer.materialize`), or rendered once from a full-size develop's (`Renderer.preview`).
struct ClippedHighlights {
    let light: CIImage
    let surround: CIImage
}

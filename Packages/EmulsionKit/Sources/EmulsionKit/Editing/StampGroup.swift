import EmulsionCore

/// Independently transferable parts of a look. Camera white balance and grain seed stay with the destination.
public enum StampGroup: CaseIterable, Sendable {
    case light, color, texture, film
}

extension EditSession {
    /// Applies only the chosen groups as one change to the current edit.
    public func stamp(_ recipe: Recipe, groups: Set<StampGroup>) {
        guard !groups.isEmpty else { return }
        if groups == Set(StampGroup.allCases) {
            apply(recipe)
            return
        }
        let source = recipe.adjustments
        var edit = groups.contains(.film) ? adjustments.converted(to: source.process) : adjustments
        if groups.contains(.light) {
            edit.exposure = source.exposure
            edit.highlights = source.highlights
            edit.shadows = source.shadows
        }
        if groups.contains(.color) {
            edit.warmth = source.warmth
            edit.tint = source.tint
            edit.color = source.color
            edit.colorMixer = source.colorMixer
        }
        if groups.contains(.texture) {
            edit.grain = source.grain
            edit.halation = source.halation
            edit.lightLeak = source.lightLeak
            edit.lightLeakVariation = source.lightLeakVariation
        }
        if groups.contains(.film) {
            edit.stock = source.stock
            edit.printMaterial = source.printMaterial
            edit.backing = source.backing
            edit.ratingStops = source.ratingStops
            edit.highlightEnergyStops = source.highlightEnergyStops
            edit.scanToning = source.scanToning
        }
        adjustments = edit
    }
}

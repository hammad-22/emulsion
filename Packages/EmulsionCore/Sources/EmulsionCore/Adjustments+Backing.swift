extension Adjustments {
    /// Whether the film has its anti-halation backing: the editor's one backing choice, since the undercoat and rem-jet
    /// return the same light (MOV-32). Removing it also turns on the stock's lamp energy, without which a clipped lamp
    /// leaves no visible rim, and putting it back turns that off again; an energy a recipe set to anything else stays.
    /// Setting the current choice changes nothing.
    public var hasAntihalationBacking: Bool {
        get { backing != .unbacked }
        set {
            guard newValue != hasAntihalationBacking else { return }
            backing = newValue ? Adjustments().backing : .unbacked
            let (removed, backed) = (stock.unbackedLampEnergyStops, Adjustments().highlightEnergyStops)
            if highlightEnergyStops == (newValue ? removed : backed) { highlightEnergyStops = newValue ? backed : removed }
        }
    }
}

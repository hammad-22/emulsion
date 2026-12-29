extension Adjustments {
    /// Whether the film has its anti-halation backing: the editor's one backing choice, since the undercoat and rem-jet
    /// return the same light (MOV-32). Removing it also turns on the stock's lamp energy where the edit has none, without
    /// which a clipped lamp leaves no visible rim. Putting it back turns the lamp energy off: at full energy even a
    /// backing's 5% return glows.
    public var hasAntihalationBacking: Bool {
        get { backing != .unbacked }
        set {
            let rest = Adjustments()
            if !newValue {
                backing = .unbacked
                if highlightEnergyStops == rest.highlightEnergyStops { highlightEnergyStops = stock.unbackedLampEnergyStops }
            } else if !hasAntihalationBacking {
                (backing, highlightEnergyStops) = (rest.backing, rest.highlightEnergyStops)
            }
        }
    }
}

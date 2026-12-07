/// What stops light at the back of the negative from returning to the emulsion (halation).
/// The magnitudes are estimates: no film maker publishes a halation measurement for either backing
/// (`docs/FILM-THEORY.md` §6.1).
public enum AntihalationBacking: String, Codable, CaseIterable, Sendable {
    /// No backing (e.g. rem-jet removed): the full single-bounce return, the strongest red glow.
    case unbacked = "none"
    /// An absorbing anti-halation undercoat between the emulsion and the base, as on current
    /// motion-picture negatives.
    case undercoat
    /// A removable black backing on the back of the base.
    case remJet

    /// Share of the unbacked return that comes back to the emulsion. Both backings are estimated at
    /// 0.05 and deliberately equal. The maker calls the undercoat product's overall performance equal and
    /// says it "controls halation even more successfully than remjet", with no measurement, so a weaker
    /// undercoat is an open decision (MOV-32; `docs/FILM-THEORY.md` §6.1).
    var returnFraction: Double {
        switch self {
        case .unbacked: 1
        case .undercoat, .remJet: 0.05
        }
    }
}

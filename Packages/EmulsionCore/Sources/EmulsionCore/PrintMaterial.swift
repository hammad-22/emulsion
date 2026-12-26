/// What the negative is printed on.
public enum PrintMaterial: String, Codable, CaseIterable, Sendable {
    /// The stock's own print film, seen by transmitted light.
    case film
    /// Glossy photo paper, seen by reflected light (`Resources/Papers/glossy-paper.json`). Fitted to a published
    /// datasheet, not checked against real prints (docs/ENGINE.md, "Reflection print").
    case paper
}

/// Renders a photo again when the app comes back after a render failed: iOS refuses GPU work in the background (MOV-224).
struct RenderRetry {
    /// Changes when the photo should be rendered again.
    private(set) var attempt = 0
    /// Read when a render starts, to tell `renderFailed` whether the app came back meanwhile.
    private(set) var activations = 0
    /// Tickets are `RenderOrder`'s: higher is newer.
    private var failedTicket: Int?
    private var shownTicket = 0

    mutating func appBecameActive() {
        activations += 1
        guard failedTicket != nil else { return }
        failedTicket = nil
        attempt += 1
    }

    mutating func renderFailed(_ ticket: Int, startedAt activation: Int) {
        guard ticket >= shownTicket else { return }
        if activation < activations { attempt += 1 } else { failedTicket = max(ticket, failedTicket ?? 0) }
    }

    /// An older frame shown after a newer render failed still leaves that one to retry.
    mutating func renderShown(_ ticket: Int) {
        shownTicket = max(ticket, shownTicket)
        if let failedTicket, ticket >= failedTicket { self.failedTicket = nil }
    }
}

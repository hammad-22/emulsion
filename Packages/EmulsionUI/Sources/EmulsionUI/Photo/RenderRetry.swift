/// Renders a photo again when the app comes back after a render failed: iOS refuses GPU work in the background (MOV-224).
struct RenderRetry {
    /// Changes when the photo should be rendered again.
    private(set) var attempt = 0
    /// Read when a render starts, to tell `renderFailed` whether the app came back meanwhile.
    private(set) var activations = 0
    private var isWaiting = false

    mutating func appBecameActive() {
        activations += 1
        guard isWaiting else { return }
        isWaiting = false
        attempt += 1
    }

    mutating func renderFailed(startedAt activation: Int) {
        if activation < activations { attempt += 1 } else { isWaiting = true }
    }

    mutating func renderSucceeded() { isWaiting = false }
}

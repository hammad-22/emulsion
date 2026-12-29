import EmulsionCore

extension Adjustments {
    /// The edit in another process. Grain and Halation mean noise and in-camera processing in the digicam process, each
    /// with its own default, so one still at rest moves to the new process's default; a value the user set carries over.
    public func converted(to process: RenderProcess) -> Adjustments {
        guard process != self.process else { return self }
        let old = Adjustments.defaults(for: self.process)
        let new = Adjustments.defaults(for: process)
        var edit = self
        edit.process = process
        for amount in [\Adjustments.grain, \.halation] where edit[keyPath: amount] == old[keyPath: amount] {
            edit[keyPath: amount] = new[keyPath: amount]
        }
        return edit
    }
}

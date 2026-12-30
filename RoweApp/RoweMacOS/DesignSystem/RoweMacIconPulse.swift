/// Routes pointer previews and committed actions into ONE input for RoweKineticIcon.
/// Per-control value state, no timers. Non-authored/legacy hover effects can still
/// finish normally; an uncommitted iconSe preview stops when the pointer exits.
struct RoweMacIconPulse {
    private(set) var epoch = 0
    private(set) var active = false
    private var previewStarted: ContinuousClock.Instant?

    mutating func enter(authored: Bool, at now: ContinuousClock.Instant = ContinuousClock().now) {
        epoch &+= 1
        if authored {
            active = true
            previewStarted = now
        }
    }

    mutating func exit() {
        guard previewStarted != nil else { return }
        cancel()
    }

    mutating func commit(at now: ContinuousClock.Instant = ContinuousClock().now) {
        // A quick mouse-down/up immediately after entry shares its first frames.
        // A later click, keyboard activation or any repeat click plays afresh.
        // Clearing the preview also means exiting won't interrupt a committed click.
        let sharePreview = previewStarted.map { $0.duration(to: now) < .milliseconds(150) } ?? false
        previewStarted = nil
        active = true
        if !sharePreview { epoch &+= 1 }
    }

    mutating func cancel() {
        active = false
        previewStarted = nil
    }
}

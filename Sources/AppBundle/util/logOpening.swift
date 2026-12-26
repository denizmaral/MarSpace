import Common

/// What the user opened is there: a line in the perf log with the time and the memory, an error if it took longer than its limit
/// - Parameter name: "window", "panel"
func logOpening(_ name: String, since start: ContinuousClock.Instant, limit: Duration) {
    let duration = ContinuousClock.now - start
    let message = "\(name) opened: ms=\(duration.milliseconds) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
    if duration > limit {
        perfLogger.error("slow: \(message, privacy: .public)")
    } else {
        perfLogger.debug("\(message, privacy: .public)")
    }
}

import Observation

/// Something that is told and goes away by itself, e.g. what was just removed or why something didn't happen. The last one counts
@MainActor
@Observable
final class ForAWhile<Value> {
    private(set) var value: Value? = nil
    @ObservationIgnored private var end: Task<(), any Error>? = nil
    @ObservationIgnored private let duration: Duration

    /// - Parameter duration: long enough to read a line and to get to its button
    init(_ duration: Duration = .seconds(8)) { self.duration = duration }

    func show(_ value: Value) {
        end?.cancel()
        self.value = value
        end = Task.startUnstructured { @MainActor [weak self, duration] in
            try await Task.sleep(for: duration)
            try Task.checkCancellation() // Another one was told after the sleep, before this task had its turn
            self?.value = nil
        }
    }

    func clear() {
        end?.cancel()
        end = nil
        if value != nil { value = nil }
    }
}

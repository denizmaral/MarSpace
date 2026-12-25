import Observation

/// Does what is asked for on a picture of the desk in a window of MarSpace, and tells for a while why it didn't happen. The user is in that
/// window: it keeps the keyboard, unless they go to something on the screen
@MainActor
@Observable
final class DeskRequests {
    var refusal: String? { lastRefusal.value }
    private let lastRefusal = ForAWhile<String>()

    func start(_ action: DeskAction) {
        Task.startUnstructured { @MainActor [weak self] in _ = try await self?.perform(action) }
    }

    @discardableResult
    func perform(_ action: DeskAction) async throws -> DeskAction.Outcome {
        let outcome = try await action.run(isInMarSpace: true) // Not whether it's the active app: macOS may take seconds to make it that
        switch outcome {
            case .done: lastRefusal.clear()
            case .refused(let refusal): lastRefusal.show(refusal.message)
        }
        return outcome
    }

    /// The user went on to something else
    func forgetTheRefusal() { lastRefusal.clear() }
}

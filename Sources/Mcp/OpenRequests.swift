import Synchronization

/// The calls that aren't answered yet. Whoever takes one out answers it: so there is one answer, and none after a cancellation
final class OpenRequests: Sendable {
    private let ids = Mutex<Set<RequestId>>([])

    /// - Returns: false if there is one with this id
    func add(_ id: RequestId) -> Bool { ids.withLock { $0.insert(id).inserted } }

    func contains(_ id: RequestId) -> Bool { ids.withLock { $0.contains(id) } }

    /// - Returns: false if somebody else did
    func take(_ id: RequestId) -> Bool { ids.withLock { $0.remove(id) != nil } }

    var count: Int { ids.withLock { $0.count } }
}

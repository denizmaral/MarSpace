import Common
import Foundation
import Observation

/// What the engine is able to do right now. The menu bar item, the panel and the settings window show it, and know nothing more
/// about it
@MainActor
@Observable
final class EngineState {
    static let shared = EngineState()

    /// The user turned MarSpace on (`enable`): it lays out the windows
    var isEnabled = true
    /// See ``WindowControlPermission``
    var mayControlWindows = false
    /// The apps that a session doesn't ask and doesn't wait for. Only ``AppAnswers`` writes it: an app comes into it when it
    /// misses the deadline, and leaves it when it answers in time again or ends
    var appsWithoutAnswer: Set<pid_t> = []
}

/// Calls `apply` after the changes of what `read` reads, for as long as the process runs. `withObservationTracking` tells only
/// about the next change, and before it. The changes of one moment on the main actor are one
@MainActor
func afterEveryChange(of read: @escaping @MainActor () -> Void, _ apply: @escaping @MainActor () -> Void) {
    withObservationTracking(read) {
        Task.startUnstructured { @MainActor in
            afterEveryChange(of: read, apply)
            apply()
        }
    }
}

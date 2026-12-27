import AppKit

/// Which process an app gets that is opened from another one
enum OpenedInstance {
    /// One of its own: macOS may still know the one that just ended. The user is in another app, so it comes without the focus
    case new
    /// The one that runs shows itself, as when the user opens its app again
    case running
}

/// Another process of an app, by one that waited for its end. Tests record it
typealias OpenNew = @MainActor (_ app: URL, _ arguments: [String]) async throws -> Void
let openNew: OpenNew = { try await openApp($0, $1, as: .new) }

/// - Throws: macOS doesn't open it. It asks the user nothing about it
@MainActor
func openApp(_ app: URL, _ arguments: [String] = [], as instance: OpenedInstance) async throws {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.arguments = arguments
    configuration.addsToRecentItems = false
    configuration.promptsUserIfNeeded = false
    switch instance {
        case .new: (configuration.createsNewApplicationInstance, configuration.activates) = (true, false)
        case .running: (configuration.createsNewApplicationInstance, configuration.activates) = (false, true)
    }
    _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
}

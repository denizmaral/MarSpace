import AppUpdate
import Common
import Foundation

/// What the user started MarSpace with, and what a restart keeps
///
/// The flags are frozen: an old version gives them to a new one, and one that it doesn't know ends it at once. macOS says of such an app that it
/// was opened, and nothing would run
struct LaunchOptions: Codable, Equatable, Sendable {
    var isReadOnly = false

    static let readOnlyFlag = "--read-only"

    var arguments: [String] { isReadOnly ? [Self.readOnlyFlag] : [] }
}

/// The job of a process that outlives MarSpace: it waits for its end and opens it again. The process runs code of the version that asks for it: this
/// isn't frozen
struct RelaunchRequest: JobRequest, Equatable {
    let parent: pid_t
    let app: URL
    let options: LaunchOptions
    let outcome: Outcome

    enum Outcome: Codable, Equatable {
        case swapped(SwappedUpdate)
        /// The old app is still in its place
        case notSwapped(ReleaseVersion)
    }

    static let flag = "--relaunch"

    /// Ends when MarSpace is open again, or can't be
    @MainActor
    func run(open: OpenNew = openNew) async {
        _ = await ProcessEnd.of(parent)
        switch outcome {
            case .notSwapped(let version): await openTheOld(app, insteadOf: version, open)
            case .swapped(let update):
                do {
                    try await open(app, options.arguments)
                } catch {
                    updateLogger.error("macOS doesn't open \(update.version, privacy: .public), the old version comes back: \(error.localizedDescription, privacy: .public)")
                    do throws(InstallFailure) {
                        try update.swapBack()
                    } catch {
                        updateLogger.error("the old version doesn't get its place back: \(error, privacy: .public)")
                        return await openTheOld(update.oldApp, insteadOf: update.version, open) // From where it is: better than no MarSpace
                    }
                    await openTheOld(app, insteadOf: update.version, open)
                }
                update.removeTheOther()
        }
    }

    @MainActor
    private func openTheOld(_ app: URL, insteadOf version: ReleaseVersion, _ open: OpenNew) async {
        do {
            try await open(app, options.arguments + [ServerArgs.failedUpdateFlag, version.description])
        } catch {
            updateLogger.error("macOS doesn't open \(app.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

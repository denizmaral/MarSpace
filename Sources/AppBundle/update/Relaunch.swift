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
    ///
    /// - Parameter isRunning: whether MarSpace still does. nil: it's asked by ``isParentRunning``
    @MainActor
    func run(open: OpenNew = openNew, isRunning: (() -> Bool)? = nil) async {
        await waitForTheEnd(isRunning ?? { isParentRunning })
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

    /// A new MarSpace that is opened while the old one runs is refused by its lock (``SingleInstance``), and none would be left. So what isn't known isn't taken for an end
    @MainActor
    private func waitForTheEnd(_ isRunning: () -> Bool) async {
        guard case .failed(let reason) = await ProcessEnd.of(parent, isTheOne: isRunning) else { return }
        updateLogger.error("macOS doesn't tell when MarSpace ends, it's looked for: \(reason, privacy: .public)")
        while isRunning() { try? await Task.sleep(for: .milliseconds(100)) } // Nobody cancels it. The user doesn't notice a tenth of a second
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

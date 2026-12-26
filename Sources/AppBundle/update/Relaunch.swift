import AppKit
import AppUpdate
import Common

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
struct RelaunchRequest: Codable, Equatable {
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

    func start(from app: URL) throws {
        guard let executable = Bundle.main.executableURL else { throw CocoaError(.executableNotLoadable) }
        try process(from: app, executable: executable.lastPathComponent).run()
    }

    /// Foundation gives it a process group of its own. launchd ends the group of a MarSpace that was started at login together with it
    func process(from app: URL, executable: String) throws -> Process {
        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/\(executable)")
        process.arguments = [Self.flag, String(decoding: try JSONEncoder().encode(self), as: UTF8.self)]
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        return process
    }

    typealias Open = @MainActor (_ app: URL, _ arguments: [String]) async throws -> Void

    /// Ends when MarSpace is open again, or can't be
    @MainActor
    func run(open: Open = Self.open) async {
        await waitForTheEnd(of: parent)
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
    private func openTheOld(_ app: URL, insteadOf version: ReleaseVersion, _ open: Open) async {
        do {
            try await open(app, options.arguments + [ServerArgs.failedUpdateFlag, version.description])
        } catch {
            updateLogger.error("macOS doesn't open \(app.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    @MainActor
    private static func open(_ app: URL, _ arguments: [String]) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false // The user is in another app
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false // An app that macOS has a question about isn't open: the old one comes back
        configuration.createsNewApplicationInstance = true // macOS may still know the one that just ended
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}

/// It has mostly ended before anybody watches it, and macOS then never tells
@MainActor
func waitForTheEnd(of pid: pid_t) async {
    await withCheckedContinuation { continuation in
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setCancelHandler { continuation.resume() } // Once, however often it's canceled
        source.setEventHandler { source.cancel() }
        source.setRegistrationHandler { if kill(pid, 0) != 0, errno == ESRCH { source.cancel() } }
        source.resume()
    }
}

import Common
import Foundation
import os

let crashLogger = Logger(subsystem: aeroSpaceAppId, category: "crash")

/// Has the process that opens MarSpace again after a crash (``WatchRequest``), as long as MarSpace runs
@MainActor
final class CrashWatch {
    static let shared = CrashWatch()

    private var watcher: Process? = nil
    private let ended: @Sendable (ProcessEnd) -> Void

    /// - Parameter ended: gets the end of the watching process when it happens, on any thread
    init(ended: @escaping @Sendable (ProcessEnd) -> Void = { CrashWatch.log($0) }) { self.ended = ended }

    /// 15 times the longest of 30 starts (median 0.4 ms, longest 3.3 ms, debug build, 2026-12-27)
    private static let slowStart: Duration = .milliseconds(50)

    func start(_ options: LaunchOptions) {
        start { try WatchRequest(parent: myPid, app: Bundle.main.bundleURL, options: options, record: CrashRecordFile.applicationSupport.url).process(from: Bundle.main.bundleURL) }
    }

    /// MarSpace goes on without it
    ///
    /// - Parameter process: isn't started yet
    func start(_ process: () throws -> Process) {
        let start = ContinuousClock.now
        do {
            let process = try process()
            process.terminationHandler = { [ended] in ended($0.end) }
            try process.run()
            watcher = process
        } catch {
            crashLogger.error("a crash won't be noticed, the watching process doesn't start: \(error.localizedDescription, privacy: .public)")
            return
        }
        let duration = ContinuousClock.now - start
        let message = "watched: ms=\(duration.milliseconds) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
        if duration > Self.slowStart {
            crashLogger.error("slow: \(message, privacy: .public)")
        } else {
            crashLogger.notice("\(message, privacy: .public)")
        }
    }

    var isWatched: Bool { watcher?.isRunning == true }

    /// The end of MarSpace is wanted. A signal and no message: one that is gone, or that hangs, can't hold up the quit
    func end() {
        watcher?.terminate()
        watcher = nil
    }

    /// While MarSpace runs it ends by itself only if it can't do its job, or breaks
    nonisolated static func isWanted(_ end: ProcessEnd) -> Bool { end == .signaled(SIGTERM) } // ``end()``, and `killall MarSpace`, which quits MarSpace too

    nonisolated private static func log(_ end: ProcessEnd) {
        if isWanted(end) {
            crashLogger.notice("the watching process was ended")
        } else {
            crashLogger.error("the watching process ended by itself, a crash won't be noticed: \(String(describing: end), privacy: .public)")
        }
    }

    /// - Returns: whether the user allows it
    typealias Tell = @MainActor (_ title: String, _ text: String) async throws -> Bool

    /// When the windows are arranged. Nothing, if this start doesn't follow a crash
    static func tellAboutTheRestart(
        _ file: CrashRecordFile = .applicationSupport,
        at now: Date = .now,
        tell: Tell = { try await UserNotification.shared.post(.crash, $0, $1, .onlyIfAllowed) },
    ) async {
        var record = file.read()
        guard record.isRestarting, let crash = record.crashes.last else { return }
        record.isRestarting = false
        do {
            try file.write(record)
            // The user can have quit before the windows were arranged. A start by hand, days later, isn't the end of that crash
            guard crash.isRecent(at: now) else {
                crashLogger.notice("the restart after the last crash isn't told: it's too long ago")
                return
            }
            RestartClock.logReturn("a crash with signal \(crash.signal)", since: crash.at, crashLogger)
            let isTold = try await tell("\(aeroSpaceAppName) crashed and was started again", "Your windows are arranged again.")
            crashLogger.notice("notification: allowed=\(isTold)")
        } catch {
            crashLogger.error("the restart isn't told: \(error.localizedDescription, privacy: .public)")
        }
    }
}

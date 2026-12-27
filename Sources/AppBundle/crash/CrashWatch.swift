import Common
import Foundation
import os

let crashLogger = Logger(subsystem: aeroSpaceAppId, category: "crash")

/// Has the process that opens MarSpace again after a crash (``WatchRequest``), as long as MarSpace runs
@MainActor
final class CrashWatch {
    static let shared = CrashWatch()

    private var watcher: Process? = nil
    /// 15 times the longest of 30 starts (median 0.4 ms, longest 3.3 ms, debug build, 2026-12-27)
    private static let slowStart: Duration = .milliseconds(50)

    func start(_ options: LaunchOptions) {
        start { try WatchRequest(parent: myPid, app: Bundle.main.bundleURL, options: options, record: CrashRecordFile.applicationSupport.url).start(from: Bundle.main.bundleURL) }
    }

    /// MarSpace goes on without it
    func start(_ watcher: () throws -> Process) {
        let start = ContinuousClock.now
        do {
            self.watcher = try watcher()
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

    var isWatched: Bool { watcher != nil }

    /// The end of MarSpace is wanted. A signal and no message: one that is gone, or that hangs, can't hold up the quit
    func end() {
        guard let watcher else { return }
        if !watcher.isRunning { crashLogger.error("the watching process had ended before: a crash wouldn't have been noticed") }
        watcher.terminate()
        self.watcher = nil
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

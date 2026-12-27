import Common
import Foundation
import os

private let startLogger = Logger(subsystem: aeroSpaceAppId, category: "start")

/// One MarSpace per user and app id: two would both move the windows. The one that runs has a lock, which the kernel gives back however it ends.
/// The debug app has another id, and runs beside the release
enum SingleInstance {
    enum Claim: Equatable {
        /// The file stays open until the process ends, and the lock is its own as long as nothing else opens the file: this type alone knows it
        case mine(file: Int32)
        case taken(by: pid_t)
        case unavailable(String)
    }

    /// What the kernel says to the wish for the lock
    enum Answer: Equatable {
        case mine
        case taken
        case failed(String)
    }

    /// One that is quitting has the lock until its end: it brings the windows back, saves the settings and may put an update in its place. A script that restarts MarSpace
    /// doesn't wait for that, and must not end up without one
    private static let longestEnd = terminationTimeout + .seconds(1)
    /// macOS answered after 12 to 22 ms (7 trials with stand-ins, 2026-12-27)
    private static let longestOpening: Duration = .seconds(5)

    /// Ends the process if MarSpace runs already
    @MainActor
    static func claimOrEnd() {
        let start = ContinuousClock.now
        let claim = claim(in: .applicationSupport, waiting: longestEnd)
        let ms = (ContinuousClock.now - start).milliseconds
        switch claim {
            case .mine: startLogger.notice("the only MarSpace: ms=\(ms)")
            // Better a MarSpace that might be two than none
            case .unavailable(let reason): startLogger.error("another MarSpace could run, it can't be found out: ms=\(ms) \(reason, privacy: .public)")
            case .taken(let running):
                startLogger.notice("MarSpace is already running: pid=\(running) ms=\(ms)")
                eprint("\(aeroSpaceAppName) is already running (process \(running))")
                let refused = RefusedCopy(besides: running)
                if case .show = refused.answer { // An alert waits for the user, macOS isn't waited for forever
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(longestOpening.milliseconds))) { exit(EXIT_CODE_TWO) }
                }
                onlyDo(endingWith: EXIT_CODE_TWO) { await refused.run() }
        }
    }

    static func claim(in folder: AppFolder, id: String = aeroSpaceAppId, waiting: Duration) -> Claim {
        do {
            try folder.make()
        } catch {
            return .unavailable(error.localizedDescription)
        }
        let file = unsafe open(folder.url.appending(path: "\(id).lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { return .unavailable(lastPosixError()) }
        let claim = claim(file: file, lock: { lock(file, waiting: waiting) }, holder: { holder(of: file) })
        if claim != .mine(file: file) { close(file) }
        return claim
    }

    /// - Parameter holder: nil: nobody has the lock
    static func claim(file: Int32, lock: () -> Answer, holder: () -> pid_t?) -> Claim {
        while true {
            switch lock() {
                case .mine: return .mine(file: file)
                case .failed(let reason): return .unavailable(reason)
                case .taken:
                    if let holder = holder() { return .taken(by: holder) }
                    // It ended between the two questions
            }
        }
    }

    private static var wholeFile: flock { flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET)) }

    /// The kernel waits, and gives the lock in the moment in which the other process ends
    private static func lock(_ file: Int32, waiting: Duration) -> Answer {
        let (seconds, attoseconds) = waiting.components
        var wish = flocktimeout(fl: wholeFile, timeout: timespec(tv_sec: Int(seconds), tv_nsec: Int(attoseconds / 1_000_000_000)))
        while unsafe fcntl(file, F_SETLKWTIMEOUT, &wish) != 0 {
            switch errno {
                case EINTR: continue
                case ETIMEDOUT, EAGAIN, EACCES: return .taken
                default: return .failed(lastPosixError())
            }
        }
        return .mine
    }

    private static func holder(of file: Int32) -> pid_t? {
        var question = wholeFile
        guard unsafe fcntl(file, F_GETLK, &question) == 0, question.l_type != Int16(F_UNLCK) else { return nil }
        return question.l_pid
    }
}

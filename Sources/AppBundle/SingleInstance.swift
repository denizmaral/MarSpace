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

    /// What it says to the question who has it
    enum Holder: Equatable {
        case process(pid_t)
        case nobody
        case failed(String)
    }

    enum Next: Equatable {
        case goOn
        /// - Parameter limit: nil: it waits for the user
        case end(RefusedCopy, limit: Duration?)
    }

    /// One that is quitting has the lock until its end, and a script that restarts MarSpace doesn't wait for that: one has to be there after both. Nobody can see from outside
    /// whether the other one is about to quit, so every refused copy waits
    private static let longestEnd = terminationTimeout + longestSaveAndUpdate
    /// After the windows are back. A whole quit with an update took 184 ms, with the windows, the check of the new app and the swap (once, 2026-12-27), and to remove an update that wasn't asked for
    /// takes 1 ms. No settings had to be saved in it: that writes one file, and logs its time. Five times as much, for a busy Mac
    private static let longestSaveAndUpdate: Duration = .seconds(1)
    /// macOS answered after 12 to 22 ms (7 trials with stand-ins, 2026-12-27). A busy Mac takes many times as long, and it costs the user nothing: they see the window, not the answer. After it no answer comes
    /// anymore, and a process that nobody sees would stay
    private static let longestOpening: Duration = .seconds(5)

    /// Ends the process if MarSpace runs already
    @MainActor
    static func claimOrEnd() {
        let start = ContinuousClock.now
        let claim = claim(in: .applicationSupport, waiting: longestEnd)
        log(claim, ContinuousClock.now - start)
        guard case .end(let refused, let limit) = next(after: claim, refused: RefusedCopy.init(besides:)) else { return }
        if let limit {
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(limit.milliseconds))) {
                log(.noAnswer(limit))
                exit(EXIT_CODE_TWO)
            }
        }
        onlyDo(endingWith: EXIT_CODE_TWO) { log(await refused.run()) }
    }

    static func next(after claim: Claim, refused: (pid_t) -> RefusedCopy) -> Next {
        switch claim {
            case .mine: return .goOn
            case .unavailable: return .goOn // Better a MarSpace that might be two than none
            case .taken(let running):
                let refused = refused(running)
                return switch refused.answer {
                    case .show: .end(refused, limit: longestOpening)
                    case .tell, .nothing: .end(refused, limit: nil)
                }
        }
    }

    private static func log(_ claim: Claim, _ duration: Duration) {
        let ms = duration.milliseconds
        switch claim {
            case .mine: startLogger.notice("the only MarSpace: ms=\(ms)")
            case .unavailable(let reason): startLogger.error("another MarSpace could run, it can't be found out: ms=\(ms) \(reason, privacy: .public)")
            case .taken(let running):
                startLogger.notice("MarSpace is already running: pid=\(running) ms=\(ms)")
                eprint("\(aeroSpaceAppName) is already running (process \(running))")
        }
    }

    private static func log(_ outcome: RefusedCopy.Outcome) {
        if outcome.isFailure {
            startLogger.error("the refused copy ends: \(outcome.description, privacy: .public)")
            eprint(outcome.description)
        } else {
            startLogger.notice("the refused copy ends: \(outcome.description, privacy: .public)")
        }
    }

    // MARK: - The lock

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

    static func claim(file: Int32, lock: () -> Answer, holder: () -> Holder) -> Claim {
        while true {
            switch lock() {
                case .mine: return .mine(file: file)
                case .failed(let reason): return .unavailable(reason)
                case .taken:
                    switch holder() {
                        case .process(let holder): return .taken(by: holder)
                        case .failed(let reason): return .unavailable(reason)
                        case .nobody: continue // It ended between the two questions
                    }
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

    private static func holder(of file: Int32) -> Holder {
        var question = wholeFile
        guard unsafe fcntl(file, F_GETLK, &question) == 0 else { return .failed(lastPosixError()) }
        return question.l_type == Int16(F_UNLCK) ? .nobody : .process(question.l_pid)
    }
}

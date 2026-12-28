import Common
import Foundation

/// The job of a process that sleeps until MarSpace ends, and opens it again if it crashed. Nobody else can: a crash runs no code of MarSpace anymore
struct WatchRequest: JobRequest, Equatable {
    let parent: pid_t
    let app: URL
    let options: LaunchOptions
    let record: URL

    static let flag = "--watch"
    /// Said once no end is missed anymore. Only tests listen
    static let ready = "watching"

    /// - Parameter offer: the button that starts MarSpace. nil: there is only "OK"
    /// - Returns: whether the user wants MarSpace to be started
    typealias Ask = @MainActor (_ title: String, _ text: String, _ offer: String?) throws -> Bool

    /// What became of the job
    enum Outcome: Equatable {
        /// Quit, or "Force Quit"
        case staysClosed(ProcessEnd)
        /// A crash can be missed
        case notWatched(ProcessEnd.Answer)
        case opened
        /// The user was asked, and doesn't want it
        case notWanted
        /// The user doesn't know that MarSpace stays closed
        case notAsked(String)
        /// The user wants it, and macOS doesn't
        case notOpened
        /// Somebody has removed it while it ran
        case appIsGone
    }

    @MainActor
    func run() async {
        let answer = await ProcessEnd.of(parent) {
            let isTheOne = isParentRunning // Before it's said: whoever hears it may end the parent at once
            print(Self.ready)
            unsafe fflush(stdout)
            return isTheOne
        }
        print(await act(on: answer))
    }

    @MainActor
    func act(on answer: ProcessEnd.Answer, at now: Date = .now, open: OpenNew = openNew, ask: Ask = { try alertWithoutApp($0, $1, offer: $2) }) async -> Outcome {
        guard case .ended(let end) = answer else {
            crashLogger.error("MarSpace isn't watched, a crash can be missed: \(String(describing: answer), privacy: .public)")
            return .notWatched(answer)
        }
        guard end.isCrash, case .signaled(let signal) = end else {
            crashLogger.notice("MarSpace ended: \(String(describing: end), privacy: .public)")
            return .staysClosed(end)
        }
        crashLogger.error("MarSpace crashed: signal=\(signal)")
        let file = CrashRecordFile(url: record)
        let record = file.read().adding(CrashRecord.Crash(at: now, signal: signal))
        do {
            try file.write(record)
        } catch {
            crashLogger.error("no restart, the crash can't be recorded: \(error.localizedDescription, privacy: .public)")
            return await start(ifWanted: .notRecorded, file, open, ask)
        }
        if !record.isRestarting { return await start(ifWanted: .tooMany(record.crashes.count), file, open, ask) }
        switch await start(open) {
            case .opened: return .opened
            case .refused, .appIsGone: break
        }
        // Nobody comes back: a start by hand, days later, isn't the end of this crash
        replace(file, CrashRecord(crashes: record.crashes))
        return await start(ifWanted: .notOpened, file, open, ask)
    }

    private enum Reason {
        case tooMany(Int)
        case notRecorded
        case notOpened

        var title: String {
            switch self {
                case .tooMany(let count): "\(aeroSpaceAppName) crashed \(count) times and isn't started again"
                case .notRecorded: "\(aeroSpaceAppName) crashed and isn't started again"
                case .notOpened: "\(aeroSpaceAppName) crashed, and macOS doesn't open it again"
            }
        }
    }

    private static let whatIsLost = "Windows of workspaces that weren't shown are at the edge of the screen until \(aeroSpaceAppName) runs."

    @MainActor
    private func start(ifWanted reason: Reason, _ file: CrashRecordFile, _ open: OpenNew, _ ask: Ask) async -> Outcome {
        guard isAppThere else {
            crashLogger.notice("the user isn't asked, the app is gone: \(app.path, privacy: .public)")
            return .appIsGone
        }
        crashLogger.notice("the user is asked: \(reason.title, privacy: .public)")
        do {
            let isWanted = try ask(reason.title, Self.whatIsLost, "Start \(aeroSpaceAppName)")
            crashLogger.notice("the user wants MarSpace: \(isWanted)")
            if !isWanted { return .notWanted }
            replace(file, CrashRecord()) // The user starts from the beginning
            switch await start(open) {
                case .opened: return .opened
                case .appIsGone: return .appIsGone
                case .refused:
                    // Without the offer: macOS has refused it a moment ago, and it would go round and round
                    _ = try ask(Reason.notOpened.title, "\(Self.whatIsLost) Open it yourself.", nil)
                    return .notOpened
            }
        } catch {
            crashLogger.error("the user doesn't know that MarSpace stays closed: \(error.localizedDescription, privacy: .public)")
            return .notAsked(error.localizedDescription)
        }
    }

    /// Without it the next start tells of a restart that wasn't, or the next crash is counted too high
    @MainActor
    private func replace(_ file: CrashRecordFile, _ record: CrashRecord) {
        do {
            try file.write(record)
        } catch {
            crashLogger.error("the record of the crashes stays as it was: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Somebody may have removed MarSpace while it ran
    private var isAppThere: Bool { FileManager.default.fileExists(atPath: app.path) }

    /// What macOS did when it was asked to open MarSpace
    private enum Opening { case opened, refused, appIsGone }

    @MainActor
    private func start(_ open: OpenNew) async -> Opening {
        guard isAppThere else {
            crashLogger.error("no restart, the app is gone: \(app.path, privacy: .public)")
            return .appIsGone
        }
        crashLogger.notice("macOS is asked to open MarSpace") // Said before: macOS may never answer
        let start = ContinuousClock.now
        do {
            try await open(app, options.arguments)
            crashLogger.notice("macOS has opened MarSpace: ms=\((ContinuousClock.now - start).milliseconds)")
            return .opened
        } catch {
            crashLogger.error("macOS doesn't open \(app.path, privacy: .public): ms=\((ContinuousClock.now - start).milliseconds) \(error.localizedDescription, privacy: .public)")
            return .refused
        }
    }
}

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

    /// - Returns: whether the user wants MarSpace to be started
    typealias Offer = @MainActor (_ title: String, _ text: String) throws -> Bool

    @MainActor
    func run() async {
        let end = await ProcessEnd.of(parent) {
            print(Self.ready)
            unsafe fflush(stdout)
            return getppid() == parent // Otherwise MarSpace had already ended, and the number can be that of another process
        }
        print(end)
        await act(on: end)
    }

    @MainActor
    func act(on end: ProcessEnd, at now: Date = .now, open: OpenNew = openNew, offer: Offer = { try alertWithoutApp($0, $1, offer: "Start \(aeroSpaceAppName)") }) async {
        guard end.isCrash, case .signaled(let signal) = end else { // Quit, "Force Quit", or nobody knows: it stays closed
            // Not to know can be a crash that is missed
            crashLogger.log(level: end == .unknown ? .error : .default, "MarSpace ended: \(String(describing: end), privacy: .public)")
            return
        }
        crashLogger.error("MarSpace crashed: signal=\(signal)")
        let file = CrashRecordFile(url: record)
        let record = file.read().adding(CrashRecord.Crash(at: now, signal: signal))
        do {
            try file.write(record)
        } catch {
            crashLogger.error("no restart, the crash can't be recorded: \(error.localizedDescription, privacy: .public)")
            return await start(ifWanted: .notRecorded, file, open, offer)
        }
        if !record.isRestarting { return await start(ifWanted: .tooMany(record.crashes.count), file, open, offer) }
        if await !start(open) {
            // Nobody comes back: a start by hand, days later, isn't the end of this crash
            replace(file, CrashRecord(crashes: record.crashes))
            await start(ifWanted: .notOpened, file, open, offer)
        }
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

    @MainActor
    private func start(ifWanted reason: Reason, _ file: CrashRecordFile, _ open: OpenNew, _ offer: Offer) async {
        guard isAppThere else {
            crashLogger.notice("the user isn't asked, the app is gone: \(app.path, privacy: .public)")
            return
        }
        crashLogger.notice("the user is asked: \(reason.title, privacy: .public)")
        do {
            let isWanted = try offer(reason.title, "Windows of workspaces that weren't shown are at the edge of the screen until \(aeroSpaceAppName) runs.")
            crashLogger.notice("the user wants MarSpace: \(isWanted)")
            if !isWanted { return }
        } catch {
            crashLogger.error("the user doesn't know that MarSpace stays closed: \(error.localizedDescription, privacy: .public)")
            return
        }
        replace(file, CrashRecord()) // The user starts from the beginning
        await start(open)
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

    @MainActor
    @discardableResult
    private func start(_ open: OpenNew) async -> Bool {
        guard isAppThere else {
            crashLogger.error("no restart, the app is gone: \(app.path, privacy: .public)")
            return false
        }
        crashLogger.notice("macOS is asked to open MarSpace") // Said before: macOS may never answer
        let start = ContinuousClock.now
        do {
            try await open(app, options.arguments)
            crashLogger.notice("macOS has opened MarSpace: ms=\((ContinuousClock.now - start).milliseconds)")
            return true
        } catch {
            crashLogger.error("macOS doesn't open \(app.path, privacy: .public): ms=\((ContinuousClock.now - start).milliseconds) \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

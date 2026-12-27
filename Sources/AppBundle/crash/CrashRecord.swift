import Common
import Foundation

/// The last crashes, for whoever has to decide after the next one. Versions read each other's record: what is here is frozen, and what comes later is optional
struct CrashRecord: Codable, Equatable {
    struct Crash: Codable, Equatable {
        let at: Date
        let signal: Int32

        /// Both ways: the clock can have been set back
        func isRecent(at now: Date) -> Bool { abs(now.timeIntervalSince(at)) < CrashRecord.span }
    }

    var crashes: [Crash] = []
    /// MarSpace is opened again, and hasn't said yet that it's back
    var isRestarting = false

    /// Decided by the owner (2026-12-27), not measured. What makes MarSpace crash is often still there after the restart, e.g. the mouse over what it stumbles on, and then every start
    /// arranges the windows again. A crash now and then is better answered by a restart each time
    static let mostRestarts = 2
    static let span: TimeInterval = 10 * 60

    /// - Returns: with this crash. Whether MarSpace is opened again is in ``isRestarting``
    func adding(_ crash: Crash) -> CrashRecord {
        let recent = crashes.filter { $0.isRecent(at: crash.at) } + [crash]
        return CrashRecord(crashes: recent, isRestarting: recent.count <= Self.mostRestarts)
    }
}

/// Not in the user defaults: they don't say when something isn't stored, and without the crashes before there is no end of the restarts
struct CrashRecordFile {
    let url: URL

    /// With the app id, as the lock (``SingleInstance``): the debug app has the same folder
    static let applicationSupport = CrashRecordFile(url: AppFolder.applicationSupport.url.appending(path: "\(aeroSpaceAppId).crashes.json"))

    /// One that can't be read counts as empty. The next crash replaces it, and is counted from then on
    func read() -> CrashRecord {
        do {
            return try JSONDecoder().decode(CrashRecord.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile { // It never crashed
            return CrashRecord()
        } catch {
            crashLogger.error("the crashes before aren't known: \(error.localizedDescription, privacy: .public)")
            return CrashRecord()
        }
    }

    func write(_ record: CrashRecord) throws {
        try AppFolder(url: url.deletingLastPathComponent()).make()
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }
}

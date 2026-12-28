import ApplicationServices
import Common
import os
import Synchronization

/// Counts accessibility calls. Every AX call is an IPC round trip that also wakes up the main thread of the target app,
/// so AX calls are the main performance and energy cost of AeroSpace (in AeroSpace itself and in other apps).
///
/// A refresh session counts its own calls (``SessionAxCost``), also the ones that its jobs make on the threads of the
/// apps after it's over (frames are sent without waiting, see `MacApp.setAxFrame`). Sessions run side by side (a
/// hotkey while a complete refresh session waits for an app): each counts only its own calls. The calls outside of
/// sessions (Mission Control) are counted together. What runs beside them can count its own calls too (focus follows mouse, the reports of
/// moved windows).
///
/// The counts are logged per refresh session at the debug level (zero cost unless the log is streamed):
///
///     log stream --level debug --predicate 'subsystem == "com.denizmaral.MarSpace" && category == "perf"'
enum AxStats {
    enum Call {
        /// An attribute, the window of an element, the element at a position
        case read
        /// Several attributes in one round trip (see `AxUiElementMock.askAll(_:_:)`): one read
        case batchedRead(additionalAttributes: Int)
        /// An attribute
        case write
        /// E.g. raise a window, press its close button
        case action
        /// A notification is subscribed or unsubscribed
        case observer
        /// A batched read of a window that was closed (it's counted as a read too)
        case batchedReadOfGoneElement
        /// A batched read that failed as a whole for another reason (it's counted as a read too)
        case batchedReadFailure
        /// Nothing is known (see `AxAnswer.noAnswer`). The question is counted too
        case noAnswer
    }

    struct Counters: Sendable, Equatable {
        var reads: Int = 0
        var writes: Int = 0
        var actions: Int = 0
        var observers: Int = 0
        /// The attributes that came along in batched reads, beyond the first of each (see `Call.batchedRead(additionalAttributes:)`):
        /// the reads that they save where the caller needs every attribute. Not in `total`
        var attributesCoalesced: Int = 0
        /// Batched reads of windows that were closed (see `AxAnswer.gone`). Not in `total`, they are reads
        var batchedReadsOfGoneElements: Int = 0
        /// Batched reads that failed otherwise than for a closed window: a busy app (`cannotComplete`), an answer that isn't one
        /// value per attribute, an app that doesn't support them. The reason is in the "batched read failed" debug line (see
        /// `AxStats.recordBatchedReadFailure(_:error:values:attributes:)`). Not in `total`, they are reads
        var batchedReadFailures: Int = 0
        /// Reads that the app didn't answer, single and batched ones. Not in `total`
        var noAnswers: Int = 0

        var total: Int { reads + writes + actions + observers }

        mutating func record(_ call: Call) {
            switch call {
                case .read: reads += 1
                case .batchedRead(let additionalAttributes):
                    reads += 1
                    attributesCoalesced += additionalAttributes
                case .batchedReadOfGoneElement: batchedReadsOfGoneElements += 1
                case .batchedReadFailure: batchedReadFailures += 1
                case .noAnswer: noAnswers += 1
                case .write: writes += 1
                case .action: actions += 1
                case .observer: observers += 1
            }
        }
    }

    /// The session that makes the call: its task, or a job that it sent to the thread of an app (see `RunLoopAction`)
    @TaskLocal static var session: SessionAxCost? = nil

    private static let outsideOfSessions = Mutex(Counters())

    static func record(_ call: Call) {
        if let session {
            session.record(call)
        } else {
            outsideOfSessions.withLock { $0.record(call) }
        }
    }

    /// Since MarSpace started
    static var callsOutsideOfSessions: Counters { outsideOfSessions.withLock { $0 } }

    /// The app didn't answer a batched read as a whole. Logged with the error at the debug level: an app that answers single
    /// reads but not batched ones would lose the frames and the native states of its windows
    /// - Parameter answer: what the error means (see ``AxAnswer/init(_:_:)``). `error` itself is only for the log
    /// - Parameter values: how many there were: `success` with another number than the attributes is a failure
    static func recordBatchedReadFailure(_ answer: AxAnswer<some Any>, error: AXError, values: Int?, attributes: [String]) {
        if case .gone = answer { record(.batchedReadOfGoneElement) } else { record(.batchedReadFailure) }
        perfLogger.debug("batched read failed: \(attributes, privacy: .public) error=\(error.rawValue) values=\(values ?? 0)")
    }

    /// A frame job fitted a window into its tile (see `TileFitting`), or placed a floating one by its size (see `FloatingFrame`): `asks` sizes after
    /// the first one, in `duration`
    static func recordSizeFitting(asks: Int, duration: Duration) {
        session?.recordSizeFitting(asks: asks, duration: duration)
    }
}

let perfLogger = Logger(subsystem: aeroSpaceAppId, category: "perf")
/// What the windows make of the sizes of their tiles, see Window.logFitting
let layoutLogger = Logger(subsystem: aeroSpaceAppId, category: "layout")

/// What a ``SessionAxCost`` is the cost of, as the perf log calls it. No free text: it's public there
enum AxWork: Sendable, CustomStringConvertible {
    /// - Parameters:
    ///   - scope: of a complete refresh session: what it asks the apps
    ///   - asked: what it was asked for, see `FullSweeps`
    case session(SessionName, scope: RefreshScope? = nil, asked: RefreshScope? = nil)
    // Outside of the refresh sessions
    case probe(app: String)
    case titles(ofWindows: Int)
    case sidewaysSwipe
    case windowUnderTheMouse
    case frameReport

    var description: String {
        switch self {
            case .session(let name, let scope, let asked):
                "\(name)" + (scope.map { " scope=\($0)" } ?? "") + (asked.map { $0 == scope ? "" : " asked=\($0)" } ?? "")
            case .probe(let app): "probe of \(app)"
            case .titles(let windows): "titles of \(windows) windows"
            case .sidewaysSwipe: "sideways swipe"
            case .windowUnderTheMouse: "window under the mouse"
            case .frameReport: "frame report"
        }
    }
}

/// The accessibility calls and the duration of one refresh session. Logged when the session is over and every job that it
/// sent to the threads of the apps is done: the jobs keep it (so do the tasks that the session starts, e.g. of the focus
/// border: the log can come later). `ms` is the session, `jobsMs` until its last job was done (a busy app answers late),
/// `outsideOfSessions` the calls outside of sessions since MarSpace started
final class SessionAxCost: Sendable {
    private struct State {
        var counters = AxStats.Counters()
        var duration: Duration? = nil
        var jobsDuration: Duration? = nil
        var footprintMegabytes: Int? = nil
        /// See `AxStats.recordSizeFitting(asks:duration:)`
        var sizeFittings = 0
        var sizeFittingAsks = 0
        var sizeFittingDuration: Duration = .zero
        /// A complete refresh session: the apps that it asked for their windows, of the running ones (see RefreshScope)
        var appsAsked: (asked: Int, of: Int)? = nil
        /// A complete refresh session: the windows whose native state it read (one batched read each)
        var nativeStateReads: Int? = nil
        /// A complete refresh session: whether it reported the changes of the apps that it wasn't asked for, and how many
        /// it found (see MissedChanges)
        var missedCheck: (check: MissedCheck, notices: Int)? = nil
    }

    let work: AxWork
    private let start = ContinuousClock.now
    private let state = Mutex(State())
    /// How long the session waited for the queue (see SessionQueue). nil: it didn't use it (a query)
    private let wait = SessionQueue.wait

    init(_ work: AxWork) { self.work = work }

    var counters: AxStats.Counters { state.withLock { $0.counters } }

    func record(_ call: AxStats.Call) { state.withLock { $0.counters.record(call) } }

    func recordAppsAsked(_ asked: Int, of total: Int) { state.withLock { $0.appsAsked = (asked, total) } }
    func recordNativeStateReads(_ windows: Int) { state.withLock { $0.nativeStateReads = windows } }
    func recordMissedCheck(_ check: MissedCheck, notices: Int) { state.withLock { $0.missedCheck = (check, notices) } }
    var missedCheck: (check: MissedCheck, notices: Int)? { state.withLock { $0.missedCheck } }

    func recordSizeFitting(asks: Int, duration: Duration) {
        state.withLock {
            $0.sizeFittings += 1
            $0.sizeFittingAsks += asks
            $0.sizeFittingDuration += duration
        }
    }

    /// A job of the session on the thread of an app is done
    func jobDidFinish() {
        let duration = ContinuousClock.now - start
        state.withLock { $0.jobsDuration = max($0.jobsDuration ?? duration, duration) }
    }

    /// The session is over, its jobs may still be under way
    func sessionDidFinish() {
        let duration = ContinuousClock.now - start
        let footprint = MemoryFootprint.megabytes
        state.withLock {
            $0.duration = $0.duration ?? duration
            $0.footprintMegabytes = $0.footprintMegabytes ?? footprint
        }
    }

    deinit {
        let now = ContinuousClock.now - start
        let (ax, duration, jobs, footprint, fittings, fittingAsks, fittingDuration, apps, nativeStates, missed) = state.withLock {
            ($0.counters, $0.duration ?? now, $0.jobsDuration, $0.footprintMegabytes, $0.sizeFittings, $0.sizeFittingAsks, $0.sizeFittingDuration, $0.appsAsked, $0.nativeStateReads, $0.missedCheck)
        }
        let jobsDuration = max(duration, jobs ?? duration)
        let outside = AxStats.callsOutsideOfSessions.total
        let queue = wait.map { wait in
            " queuedMs=\(wait.queued.milliseconds) depth=\(wait.depth)" +
                (wait.coalesced.map { " coalesced=\($0)" } ?? "") + (wait.isRerun.map { " rerun=\($0)" } ?? "")
        } ?? ""
        // The frames sent on the screen are fitted into their tiles: asks for less, when a window rounds its tile up
        let missedLine = Self.missedCheckFields(missed)
        let refresh = (apps.map { " apps=\($0.asked)/\($0.of)" } ?? "") + (nativeStates.map { " nativeStates=\($0)" } ?? "") + missedLine
        let fitting = fittings == 0 ? "" : " sizeFittings=\(fittings) sizeFittingAsks=\(fittingAsks) sizeFittingMs=\(fittingDuration.milliseconds)"
        perfLogger.debug(
            "session=\(self.work.description, privacy: .public) axReads=\(ax.reads) axAttrsCoalesced=\(ax.attributesCoalesced) axBatchFailures=\(ax.batchedReadFailures) axBatchesOfGone=\(ax.batchedReadsOfGoneElements) noAnswer=\(ax.noAnswers) axWrites=\(ax.writes) axActions=\(ax.actions) axObservers=\(ax.observers) ms=\(duration.milliseconds) jobsMs=\(jobsDuration.milliseconds)\(queue, privacy: .public)\(refresh, privacy: .public)\(fitting, privacy: .public) footprintMB=\(footprint ?? -1) outsideOfSessions=\(outside)",
        )
    }
}

extension SessionAxCost {
    /// The fields of the perf line of a full sweep: whether it reported the changes of the apps that it wasn't asked for,
    /// and how many it found. Not reported (the window server was blind): suppressed. No count for a sweep asked for every app
    /// (it collects nothing), empty for a scoped session
    static func missedCheckFields(_ missed: (check: MissedCheck, notices: Int)?) -> String {
        guard let missed else { return "" }
        return switch missed.check {
            case .on: " missedCheck=on missed=\(missed.notices)"
            case .off(.notWidened): " missedCheck=\(missed.check)" // It collects nothing
            case .off: " missedCheck=\(missed.check) missedSuppressed=\(missed.notices)"
        }
    }
}

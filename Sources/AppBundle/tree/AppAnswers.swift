import Common

/// Whether an app answers the requests that the sessions wait for in time (`deadline`). An app that misses it is
/// degraded: a hung or very busy app doesn't hold up the sessions. It isn't asked, and the answers are what MarSpace
/// knows without asking (the fallbacks of ``answer(_:orElse:_:)``), until it answers a probe in time
///
/// Every miss costs a session the deadline, and the other sessions wait for it. An app that keeps missing it doesn't hold
/// them up all the time: the sooner it misses the deadline again after it recovered, the longer is the pause before it's
/// asked again (see ``pauseAfterMiss()``)
@MainActor
final class AppAnswers {
    /// The longest pause before a probe, in deadlines: an app that misses the deadline right after every recovery holds up
    /// the sessions for at most a ninth of the time. Not longer: the windows that the app opens meanwhile aren't noticed
    private static let maxPauseInDeadlines = 8

    let deadline: Duration
    private var maxPause: Duration { deadline * Self.maxPauseInDeadlines }
    /// The app missed the deadline and hasn't answered a probe in time since: it isn't asked, and isn't waited for
    private(set) var isDegraded = false
    /// Counts the recoveries: a request that was asked before the app answered again and misses its deadline after it
    /// doesn't degrade the app again (it doesn't rely on the order in which the main actor runs the two)
    private var recoveries = 0
    private var lastRecoveryAt: ContinuousClock.Instant? = nil
    /// Before the last probe
    private var pause: Duration = .zero
    private let appName: () -> String
    private let now: () -> ContinuousClock.Instant
    /// Asks the app after the pause what a session asks it, without a session that waits for it: tells how long the app took
    /// with ``didAnswerProbe(in:)``, once it answers. Sent when the app misses the deadline, and again when it answers the
    /// probe too late
    private let probe: (_ pause: Duration) -> Void
    /// The app answers in time again: e.g. its windows are refreshed
    private let didRecover: () -> Void

    init(
        deadline: Duration,
        appName: @escaping () -> String,
        now: @escaping () -> ContinuousClock.Instant = { .now },
        probe: @escaping (_ pause: Duration) -> Void,
        didRecover: @escaping () -> Void,
    ) {
        self.deadline = deadline
        self.appName = appName
        self.now = now
        self.probe = probe
        self.didRecover = didRecover
    }

    /// The answer to `request` within `deadline`, else `fallback`, also while the app is degraded
    ///
    /// No deadline in the startup session (the apps that launch with the login are slow, and their windows find their
    /// places of the previous run only while it runs), and for requests that can't be canceled
    func answer<T: Sendable>(
        _ cm: CancellationMode,
        orElse fallback: () -> T,
        _ request: @escaping @MainActor @Sendable () async throws -> T,
    ) async throws -> T {
        if isDegraded { return fallback() }
        if cm == .nonCancellable || isStartup { return try await request() }
        let recoveriesBefore = recoveries
        switch try await withDeadline(deadline, request) {
            case .answered(let value): return value
            case .deadlinePassed:
                if recoveries == recoveriesBefore { didMissDeadline() }
                return fallback()
        }
    }

    private func didMissDeadline() {
        if isDegraded { return }
        isDegraded = true
        pause = pauseAfterMiss()
        perfLogger.error("\(self.appName(), privacy: .public) doesn't answer within \(String(describing: self.deadline), privacy: .public): the sessions go on without it until it answers, it's asked again in \(self.pause.milliseconds) ms")
        startProbe()
    }

    /// None for an app that was fine: it may be busy for a moment, its windows are refreshed as soon as it answers. One that
    /// recovered less than ``maxPause`` ago misses the deadline again and again
    private func pauseAfterMiss() -> Duration {
        guard let lastRecoveryAt, now() - lastRecoveryAt < maxPause else { return .zero }
        return longerPause
    }

    private var longerPause: Duration { min(max(pause * 2, deadline), maxPause) }

    /// Not a part of the session that missed the deadline: the session is logged when it's over, not when the app answers
    /// again (see SessionAxCost), and the probe doesn't count towards it
    private func startProbe() {
        AxStats.$session.withValue(nil) { $refreshSessionEvent.withValue(nil) { probe(pause) } }
    }

    /// - Parameter duration: how long the app took for what a session asks it. Longer than the deadline: the next session
    ///   would miss it again, the app isn't asked by the sessions yet
    func didAnswerProbe(in duration: Duration) {
        guard isDegraded else { return }
        if duration > deadline {
            pause = longerPause
            perfLogger.error("\(self.appName(), privacy: .public) answers too late for the sessions: ms=\(duration.milliseconds), it's asked again in \(self.pause.milliseconds) ms")
            startProbe()
            return
        }
        isDegraded = false
        recoveries += 1
        lastRecoveryAt = now()
        perfLogger.notice("\(self.appName(), privacy: .public) answers again: ms=\(duration.milliseconds)")
        didRecover()
    }
}

/// How long an app takes for what a complete refresh session asks it: to list its windows, and their native states. It
/// stops when the app took longer than `deadline`: it's too late then
func timeForTheQuestionsOfASession<Window: AxUiElementMock>(_ windows: [Window], deadline: Duration, listWindows: () -> Void) -> Duration {
    let start = ContinuousClock.now
    listWindows()
    for window in windows {
        if ContinuousClock.now - start > deadline { break }
        _ = nativeState(of: window)
    }
    return ContinuousClock.now - start
}

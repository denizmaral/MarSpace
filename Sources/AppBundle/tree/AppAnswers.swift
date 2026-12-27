import Common
import Foundation

/// Whether an app answers the requests that the sessions wait for in time (`deadline`). An app that misses it, or that isn't reached (``NoAnswer``), is
/// degraded: a hung or very busy app doesn't hold up the sessions. It isn't asked, and the answers are what MarSpace
/// knows without asking (the fallbacks of ``answer(_:orElse:_:)``), until it answers a probe in time
///
/// Every miss costs a session the deadline, and the other sessions wait for it. An app that keeps missing it doesn't hold
/// them up all the time: the sooner it misses the deadline again after it recovered, the longer is the pause before it's
/// asked again (see ``pauseAfterMiss()``)
@MainActor
final class AppAnswers {
    /// How long the sessions are left alone by an app for every deadline that they waited for it, in deadlines: in the long
    /// run, it holds them up for at most a ninth of the time. Both follow from it: the longest pause before a probe, and how
    /// long an app has to be fine for its misses to be forgotten (one that misses the deadline less often needs no pause).
    ///
    /// The evidence is the log of 2026-12-14, 21:37:38 to 21:38:29: Terminal missed a deadline of 1 s 17 times in these 52 s
    /// (Mail 11 times, Calendar 10 times). With the pauses 0, 1, 2, 4, 8, 8, ... s, it's at most 9 times. Not more: a longer
    /// pause saves little (16 makes it 7 times), and the windows that the app opens meanwhile aren't noticed
    private static let deadlinesBetweenMisses = 8

    let deadline: Duration
    /// See ``deadlinesBetweenMisses``
    private var intervalBetweenMisses: Duration { deadline * Self.deadlinesBetweenMisses }
    /// The app missed the deadline and hasn't answered a probe in time since: it isn't asked, and isn't waited for
    private(set) var isDegraded: Bool {
        get { engine.appsWithoutAnswer.contains(pid) }
        set { if newValue { engine.appsWithoutAnswer.insert(pid) } else { engine.appsWithoutAnswer.remove(pid) } }
    }
    /// See ``appDidEnd()``
    private var hasEnded = false
    /// Counts the recoveries: a request that was asked before the app answered again and misses its deadline after it
    /// doesn't degrade the app again (it doesn't rely on the order in which the main actor runs the two)
    private var recoveries = 0
    private var lastRecoveryAt: ContinuousClock.Instant? = nil
    /// Before the last probe
    private var pause: Duration = .zero
    private let pid: pid_t
    private let engine: EngineState
    private let appName: () -> String
    private let now: () -> ContinuousClock.Instant
    /// Asks the app after the pause what a session asks it, without a session that waits for it: tells how long the app took
    /// with ``didAnswerProbe(in:)``, or that there was no answer with ``didNotAnswerProbe(after:)``. Sent when the app misses the deadline, and
    /// again when it answers the probe too late or not at all
    private let probe: (_ pause: Duration) -> Void
    /// The app answers in time again: e.g. its windows are refreshed
    private let didRecover: () -> Void
    /// The process of the app exists
    private let isAlive: () -> Bool
    /// The app is gone, and so are its windows. It ends with ``appDidEnd()``
    private let end: () async -> Void

    init(
        pid: pid_t,
        engine: EngineState,
        deadline: Duration,
        appName: @escaping () -> String,
        now: @escaping () -> ContinuousClock.Instant = { .now },
        probe: @escaping (_ pause: Duration) -> Void,
        didRecover: @escaping () -> Void,
        isAlive: @escaping () -> Bool,
        end: @escaping () async -> Void,
    ) {
        self.pid = pid
        self.engine = engine
        self.deadline = deadline
        self.appName = appName
        self.now = now
        self.probe = probe
        self.didRecover = didRecover
        self.isAlive = isAlive
        self.end = end
    }

    /// The answer to `request` within `deadline`, else `fallback`, also while the app is degraded
    ///
    /// A `request` that throws ``NoAnswer`` is a miss too, with or without a deadline. Unless the process is gone: the app ended, and macOS didn't say so yet
    /// (`NSRunningApplication.isTerminated`). Its windows go now. An app that is still ending keeps them until then
    ///
    /// No deadline in the startup session (the apps that launch with the login are slow, and their windows find their
    /// places of the previous run only while it runs), and for requests that can't be canceled
    func answer<T: Sendable>(
        _ cm: CancellationMode,
        orElse fallback: () -> T,
        _ request: @escaping @MainActor @Sendable () async throws -> T,
    ) async throws -> T {
        if isDegraded { return fallback() }
        let recoveriesBefore = recoveries
        let miss: Miss
        do {
            if cm == .nonCancellable || isStartup { return try await request() }
            switch try await withDeadline(deadline, request) {
                case .answered(let value): return value
                case .deadlinePassed: miss = .tooLate
            }
        } catch let reason as NoAnswer {
            if !isAlive() { await end() }
            miss = .noAnswer(reason)
        }
        if recoveries == recoveriesBefore { didNotAnswer(miss) }
        return fallback()
    }

    private enum Miss {
        case tooLate
        case noAnswer(NoAnswer)
    }

    /// What `ask` says to each of the questions, one after the other. The first one that isn't answered in time ends it, without
    /// the rest: the deadline is about one question, an app with many windows isn't taken for a hung one
    func answerEach<Question: Hashable & Sendable, T: Sendable>(
        of questions: [Question],
        _ ask: @escaping @MainActor @Sendable (Question) async throws -> T,
    ) async throws -> [Question: T] {
        var result: [Question: T] = [:]
        for question in questions {
            guard let answer = try await answer(.cancellable, orElse: { T?.none }, { try await ask(question) }) else { break }
            result[question] = answer
        }
        return result
    }

    /// It mostly was a hung app that the user forced to quit: it never answers again. What it was asked before can still miss
    /// the deadline afterwards
    func appDidEnd() {
        hasEnded = true
        isDegraded = false
    }

    private func didNotAnswer(_ miss: Miss) {
        if isDegraded || hasEnded { return }
        isDegraded = true
        pause = pauseAfterMiss()
        perfLogger.error("\(self.appName(), privacy: .public) doesn't answer (\(String(describing: miss), privacy: .public)): the sessions go on without it until it answers, it's asked again in \(self.pause.milliseconds) ms")
        startProbe(after: pause)
    }

    /// None for an app that was fine: it may be busy for a moment, its windows are refreshed as soon as it answers. One that
    /// recovered less than ``intervalBetweenMisses`` ago misses the deadline again and again
    private func pauseAfterMiss() -> Duration {
        guard let lastRecoveryAt, now() - lastRecoveryAt < intervalBetweenMisses else { return .zero }
        return longerPause
    }

    private var longerPause: Duration { min(max(pause * 2, deadline), intervalBetweenMisses) }

    /// Not a part of the session that missed the deadline: the session is logged when it's over, not when the app answers
    /// again (see SessionAxCost), and the probe doesn't count towards it
    private func startProbe(after pause: Duration) {
        AxStats.$session.withValue(nil) { $refreshSessionEvent.withValue(nil) { probe(pause) } }
    }

    /// - Parameter duration: how long it took until there was no answer. An app that hangs is asked again at once: the question waits by itself until the accessibility API
    ///   gives up (1.5 s, longer than the deadline), and the app is noticed as soon as it goes on. One that can't be reached at all fails right away, it's left alone longer
    ///   every time
    func didNotAnswerProbe(after duration: Duration) {
        guard isDegraded else { return }
        if duration > deadline { return startProbe(after: .zero) }
        pause = longerPause
        perfLogger.error("\(self.appName(), privacy: .public) still can't be reached: ms=\(duration.milliseconds), it's asked again in \(self.pause.milliseconds) ms")
        startProbe(after: pause)
    }

    /// - Parameter duration: how long the app took for what a session asks it. Longer than the deadline: the next session
    ///   would miss it again, the app isn't asked by the sessions yet
    func didAnswerProbe(in duration: Duration) {
        guard isDegraded else { return }
        if duration > deadline {
            pause = longerPause
            perfLogger.error("\(self.appName(), privacy: .public) answers too late for the sessions: ms=\(duration.milliseconds), it's asked again in \(self.pause.milliseconds) ms")
            startProbe(after: pause)
            return
        }
        isDegraded = false
        recoveries += 1
        lastRecoveryAt = now()
        perfLogger.notice("\(self.appName(), privacy: .public) answers again: ms=\(duration.milliseconds)")
        didRecover()
    }
}

/// How long `ask` takes to ask an app. It gets a function that tells whether the deadline hasn't passed yet, for before every
/// question
func timeToAnswer(
    deadline: Duration,
    now: @escaping () -> ContinuousClock.Instant = { .now },
    _ ask: (_ isInTime: () -> Bool) throws -> Void,
) rethrows -> Duration {
    let start = now()
    try ask { now() - start <= deadline }
    return now() - start
}

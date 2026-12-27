@testable import AppBundle
import AppKit
import Common
import Synchronization
import Testing

/// An app that misses the deadline isn't asked and isn't waited for until it answers again, see AppAnswers
@MainActor
@Suite(.serializedGlobally)
struct AppAnswersTest {
    final class Events {
        /// Before every probe
        var pauses: [Duration] = []
        var probes: Int { pauses.count }
        var recoveries = 0
    }

    @Test func testAnAppThatMissesTheDeadlineIsntAskedUntilItAnswersAgain() async throws {
        let thread = startRunLoopThread()
        defer { stop(thread) }
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(100), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        let asked = Mutex(0)
        let request: @MainActor @Sendable () async throws -> Int = {
            try await thread.runInLoop(.cancellable) { _ -> Int in
                asked.withLock { $0 += 1 }
                return 1
            }
        }
        let busy = DispatchSemaphore(value: 0)
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in busy.wait() } // The app hangs

        var start = ContinuousClock.now
        #expect(try await answers.answer(.cancellable, orElse: { -1 }, request) == -1) // The fallback, at the deadline
        #expect(ContinuousClock.now - start < .milliseconds(600))
        #expect(answers.isDegraded)
        #expect(events.probes == 1)

        start = ContinuousClock.now
        #expect(try await answers.answer(.cancellable, orElse: { -2 }, request) == -2) // Not asked, not waited for
        #expect(ContinuousClock.now - start < .milliseconds(50))
        #expect(events.probes == 1) // One probe

        busy.signal()
        try await thread.runInLoop(.cancellable) { _ in } // The jobs run in order
        #expect(asked.withLock { $0 } == 0) // The canceled request did nothing
        #expect(answers.isDegraded) // The thread is free, but the app answers only when it answers the probe

        answers.didAnswerProbe(in: .milliseconds(1))
        answers.didAnswerProbe(in: .milliseconds(1)) // Once
        #expect(!answers.isDegraded)
        #expect(events.recoveries == 1)
        #expect(try await answers.answer(.cancellable, orElse: { -3 }, request) == 1) // Asked again
        #expect(asked.withLock { $0 } == 1)
    }

    @Test func testRequestsThatCantBeCanceledHaveNoDeadline() async throws {
        let thread = startRunLoopThread()
        defer { stop(thread) }
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(50), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: {})
        let busy = DispatchSemaphore(value: 0)
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in busy.wait() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { busy.signal() }
        let answer = try await answers.answer(.nonCancellable, orElse: { -1 }) { try await thread.runInLoop(.nonCancellable) { _ -> Int in 1 } }
        #expect(answer == 1)
        #expect(!answers.isDegraded)
        #expect(events.probes == 0)
    }

    /// The apps that launch with the login are slow: the startup session waits for them
    @Test func testTheStartupSessionHasNoDeadline() async throws {
        let thread = startRunLoopThread()
        defer { stop(thread) }
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(50), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: {})
        let busy = DispatchSemaphore(value: 0)
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in busy.wait() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { busy.signal() }
        let answer = try await $refreshSessionEvent.withValue(.startup) {
            try await answers.answer(.cancellable, orElse: { -1 }) { try await thread.runInLoop(.cancellable) { _ -> Int in 1 } }
        }
        #expect(answer == 1)
        #expect(!answers.isDegraded)
        #expect(events.probes == 0)
    }

    /// A request that was asked before the app answered again, and missed its deadline after it, doesn't degrade the app
    /// again
    @Test func testAMissFromBeforeARecoveryDoesntDegradeAgain() async throws {
        let thread = startRunLoopThread()
        defer { stop(thread) }
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .milliseconds(100), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        let busy = DispatchSemaphore(value: 0)
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in busy.wait() }
        defer { busy.signal() }
        let first = Task.startUnstructured { @MainActor () throws in
            _ = try await answers.answer(.cancellable, orElse: { -1 }) { try await thread.runInLoop(.cancellable) { _ -> Int in 1 } }
        }
        try await Task.sleep(for: .milliseconds(50))
        // Asked before the app answers again, misses its deadline after it
        let lateIsAsked = Mutex(false), lateIsAnswered = Mutex(false)
        let late = Task.startUnstructured { @MainActor () throws in
            _ = try await answers.answer(.cancellable, orElse: { -1 }) {
                lateIsAsked.withLock { $0 = true }
                return try await thread.runInLoop(.cancellable) { _ -> Int in 1 }
            }
            lateIsAnswered.withLock { $0 = true }
        }
        for _ in 0 ..< 1000 where !lateIsAsked.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
        // Asked while the app wasn't degraded yet: else it would get the fallback, and nothing here would be tested
        #expect(lateIsAsked.withLock { $0 })
        #expect(events.probes == 0)
        try await first.value // Missed: degraded
        #expect(answers.isDegraded)
        // Still waiting when the app answers again: else it missed before the recovery (the main actor was held up)
        #expect(!lateIsAnswered.withLock { $0 })
        answers.didAnswerProbe(in: .milliseconds(1)) // As if the probe got its answer
        #expect(!answers.isDegraded)
        try await late.value
        #expect(!answers.isDegraded)
        #expect(events.probes == 1)
        #expect(events.recoveries == 1)
    }

    /// An app that misses the deadline again and again holds up the sessions each time (Terminal, Mail and Calendar did it 38
    /// times in 52 seconds): the pauses get longer
    @Test func testTheSoonerItMissesTheDeadlineAgainTheLongerIsThePause() async throws {
        let events = Events()
        let deadline = Duration.milliseconds(10)
        var now = ContinuousClock.now
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: deadline, appName: { "test" }, now: { now }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        for _ in 0 ..< 6 {
            try await miss(answers)
            answers.didAnswerProbe(in: .milliseconds(1))
        }
        #expect(events.pauses == [.zero, deadline, deadline * 2, deadline * 4, deadline * 8, deadline * 8])
        #expect(events.recoveries == 6)

        now += deadline * 8 // It was fine for long enough: busy for a moment again
        try await miss(answers)
        #expect(events.pauses.last == .zero)
    }

    /// The window and the panel say which apps don't answer
    @Test func testAnAppThatEndsIsntOneWithoutAnAnswer() async throws {
        let (engine, events) = (EngineState(), Events())
        func appAnswers(pid: pid_t) -> AppAnswers {
            AppAnswers(pid: pid, engine: engine, deadline: .milliseconds(20), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: {})
        }
        let (forcedToQuit, hung) = (appAnswers(pid: 1), appAnswers(pid: 2))
        try await miss(forcedToQuit)
        try await miss(hung)
        assertEquals(engine.appsWithoutAnswer, [1, 2])
        forcedToQuit.appDidEnd()
        assertEquals(engine.appsWithoutAnswer, [2])
        hung.didAnswerProbe(in: .milliseconds(1))
        assertEquals(engine.appsWithoutAnswer, [])

        // It ends while it's asked
        let quits = appAnswers(pid: 3)
        let probes = events.probes
        assertEquals(try await quits.answer(.cancellable, orElse: { -1 }) {
            quits.appDidEnd()
            try await Task.sleep(for: .seconds(10))
            return 1
        }, -1)
        assertEquals(engine.appsWithoutAnswer, [])
        assertEquals(events.probes, probes)
    }

    /// It answers, but a session would miss the deadline again
    @Test func testAnAppThatAnswersTheProbeTooLateIsntAskedByTheSessions() async throws {
        let events = Events()
        let deadline = Duration.milliseconds(10)
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: deadline, appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        try await miss(answers)
        for _ in 0 ..< 5 { answers.didAnswerProbe(in: deadline * 2) }
        #expect(answers.isDegraded)
        #expect(events.recoveries == 0)
        #expect(events.pauses == [.zero, deadline, deadline * 2, deadline * 4, deadline * 8, deadline * 8])

        answers.didAnswerProbe(in: deadline)
        #expect(!answers.isDegraded)
        #expect(events.recoveries == 1)
    }

    /// Every question is answered quickly, all of them aren't
    @Test func testTheProbeTakesAsLongAsAllQuestionsUntilItsTooLate() {
        var now = ContinuousClock.now
        var asked = 0
        let duration = timeToAnswer(deadline: .seconds(1), now: { now }) { isInTime in
            while asked < 10, isInTime() {
                asked += 1
                now += .milliseconds(300)
            }
        }
        #expect(duration == .milliseconds(1200))
        #expect(asked == 4)
    }

    /// It read as an empty answer. Also where there is no deadline: when MarSpace starts, and for a request that can't be canceled
    @Test(arguments: [CancellationMode.cancellable, .nonCancellable], [false, true])
    func testNoAnswerIsAMiss(_ cm: CancellationMode, isStartup: Bool) async throws {
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .seconds(1), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        try await $refreshSessionEvent.withValue(isStartup ? .startup : nil) {
            assertEquals(try await answers.answer(cm, orElse: { -1 }) { throw NoAnswer.notReached }, -1)
            #expect(answers.isDegraded)
            assertEquals(try await answers.answer(cm, orElse: { -2 }) { 1 }, -2)
        }
        assertEquals(events.pauses, [.zero])
        answers.didAnswerProbe(in: .milliseconds(1))
        assertEquals(events.recoveries, 1)
        assertEquals(try await answers.answer(cm, orElse: { -3 }) { 1 }, 1)
    }

    /// An app that ended while it was asked
    @Test func testAnAppThatEndedIsNotAskedAgain() async throws {
        let events = Events()
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: .seconds(1), appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: {})
        assertEquals(try await answers.answer(.cancellable, orElse: { -1 }) {
            answers.appDidEnd()
            throw NoAnswer.notReached
        }, -1)
        #expect(!answers.isDegraded)
        assertEquals(events.probes, 0)
    }

    /// One that can't be reached fails right away: it was asked again 4 times a second, without an end. One that hangs is asked again at once, the question waits by itself
    @Test func testAProbeThatFailsAtOnceIsRepeatedAfterLongerAndLongerPauses() async throws {
        let events = Events()
        let deadline = Duration.milliseconds(10)
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: deadline, appName: { "test" }, probe: { events.pauses.append($0) }, didRecover: { events.recoveries += 1 })
        try await miss(answers)
        for _ in 0 ..< 5 { answers.didNotAnswerProbe(after: .zero) }
        assertEquals(events.pauses, [.zero, deadline, deadline * 2, deadline * 4, deadline * 8, deadline * 8])
        answers.didNotAnswerProbe(after: deadline * 3 / 2)
        answers.didNotAnswerProbe(after: .zero)
        assertEquals(events.pauses.suffix(2), [.zero, deadline * 8])
        #expect(answers.isDegraded)
        answers.didAnswerProbe(in: .zero)
        answers.didNotAnswerProbe(after: .zero) // Too late
        assertEquals(events.probes, 8)
        assertEquals(events.recoveries, 1)
    }

    /// The numbers of the log of 2026-12-14: an app that misses the deadline of every session, each one right after a recovery,
    /// holds them up 9 times in 52 seconds, not 17 times
    @Test func testAnAppThatMissesEveryDeadlineHoldsUpTheSessionsAFewTimes() async throws {
        let events = Events()
        let deadline = Duration.milliseconds(10) // Stands for the second of the log
        let start = ContinuousClock.now
        var now = start
        let answers = AppAnswers(pid: 1, engine: EngineState(), deadline: deadline, appName: { "test" }, now: { now }, probe: { now += $0 }, didRecover: { events.recoveries += 1 })
        var misses = 0
        while now - start < deadline * 52 {
            now += deadline
            try await miss(answers)
            misses += 1
            answers.didAnswerProbe(in: .zero)
        }
        #expect(misses == 9)
    }

    /// The app doesn't answer a request of a session in time
    private func miss(_ answers: AppAnswers) async throws {
        let answer = try await answers.answer(.cancellable, orElse: { -1 }) {
            try await Task.sleep(for: .seconds(60))
            return 1
        }
        #expect(answer == -1)
    }

    private func startRunLoopThread() -> Thread {
        let thread = Thread {
            RunLoop.current.add(Port(), forMode: .default) // A run loop without a source returns right away
            CFRunLoopRun()
        }
        thread.start()
        return thread
    }

    private func stop(_ thread: Thread) {
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
    }
}

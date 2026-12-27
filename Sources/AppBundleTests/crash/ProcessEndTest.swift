@testable import Common
import Foundation
import Testing

struct ProcessEndTest {
    /// Without a crash: macOS would write a report of each one
    @Test(arguments: [
        ("exit 0", ProcessEnd.exited(0)),
        ("exit 3", .exited(3)),
        ("kill -TERM $$", .signaled(SIGTERM)),
        ("kill -KILL $$", .signaled(SIGKILL)),
    ])
    func theKernelTellsHowAProcessEnded(_ script: String, _ end: ProcessEnd) async throws {
        let script = try Script("read; \(script)")
        defer { script.end() }
        let answer = await ProcessEnd.of(script.pid) {
            script.goOn() // Now nothing is missed anymore
            return true
        }
        #expect(answer == .ended(end))
    }

    @Test func nobodyKnowsHowOneEndedThatIsGone() async throws {
        let script = try Script("exit 3")
        defer { script.end() }
        script.waitUntilItIsGone()
        #expect(await ProcessEnd.of(script.pid) { true } == .hadEnded)
    }

    /// The number is given to another process, which isn't waited for
    @Test func anotherProcessWithTheNumberIsntTheOne() async throws {
        let script = try Script("read")
        defer { script.end() }
        #expect(await ProcessEnd.of(script.pid) { false } == .isAnother)
        #expect(script.isRunning)
    }

    /// Nobody but the system may ask about launchd. That isn't an end: it runs as long as the Mac
    @Test func aQuestionThatIsRefusedIsNoEnd() async {
        #expect(await ProcessEnd.of(1) { true } == .failed(lastPosixError(EACCES)))
    }

    /// What it has started has its output too, and would keep the test waiting
    @Test func aScriptThatHangsIsEndedWithAllOfIt() async throws {
        let script = try Script("(sleep 60; print late) & wait", deadline: 0.1)
        defer { script.end() }
        var lines: [String] = []
        for try await line in script.lines { lines.append(line) }
        #expect(lines.isEmpty)
    }

    @Test(arguments: [SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS])
    func theseSignalsAreCrashes(_ signal: Int32) {
        #expect(ProcessEnd(waitStatus: signal) == .signaled(signal))
        #expect(ProcessEnd.signaled(signal).isCrash)
        #expect(ProcessEnd(waitStatus: signal | 0x80).isCrash) // With a core image
    }

    @Test(arguments: [.exited(0), .exited(SIGSEGV), .signaled(SIGKILL), .signaled(SIGTERM), .signaled(SIGINT), .signaled(SIGQUIT), .signaled(SIGHUP), .tookTooLong] as [ProcessEnd])
    func theseEndsAreNone(_ end: ProcessEnd) {
        #expect(!end.isCrash)
    }
}

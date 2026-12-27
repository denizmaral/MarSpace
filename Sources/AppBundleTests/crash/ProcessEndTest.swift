@testable import Common
import Foundation
import Testing

struct ProcessEndTest {
    private func run(_ script: String) throws -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script]
        try process.run()
        return process
    }

    /// Without a crash: macOS would write a report of each one
    @Test(arguments: [
        ("exit 0", ProcessEnd.exited(0)),
        ("exit 3", .exited(3)),
        ("kill -TERM $$", .signaled(SIGTERM)),
        ("kill -KILL $$", .signaled(SIGKILL)),
    ])
    func theKernelTellsHowAProcessEnded(_ script: String, _ end: ProcessEnd) async throws {
        let process = try run("sleep 0.2; \(script)")
        #expect(await ProcessEnd.of(process.processIdentifier) == end)
    }

    @Test func nobodyKnowsHowOneEndedThatIsGone() async throws {
        let process = try run("exit 3")
        process.waitUntilExit()
        #expect(await ProcessEnd.of(process.processIdentifier) == .unknown)
    }

    /// The number is given to another process, which isn't waited for
    @Test func anotherProcessWithTheNumberIsntTheOne() async throws {
        let process = try run("sleep 60")
        defer { process.terminate() }
        #expect(await ProcessEnd.of(process.processIdentifier) { false } == .unknown)
        #expect(process.isRunning)
    }

    @Test(arguments: [SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS])
    func theseSignalsAreCrashes(_ signal: Int32) {
        #expect(ProcessEnd(waitStatus: signal) == .signaled(signal))
        #expect(ProcessEnd.signaled(signal).isCrash)
        #expect(ProcessEnd(waitStatus: signal | 0x80).isCrash) // With a core image
    }

    @Test(arguments: [.exited(0), .exited(SIGSEGV), .signaled(SIGKILL), .signaled(SIGTERM), .signaled(SIGINT), .signaled(SIGQUIT), .signaled(SIGHUP), .unknown, .tookTooLong] as [ProcessEnd])
    func theseEndsAreNone(_ end: ProcessEnd) {
        #expect(!end.isCrash)
    }
}

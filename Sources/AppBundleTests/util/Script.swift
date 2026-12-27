import Foundation

/// A script of zsh as a real process, for a test that needs one at a certain step. Nothing in it goes by a time: the test hears what it says, and lets it go on.
/// If something in it hangs, it's ended with all that it has started: the test fails, and not the run
final class Script {
    private let process = Process()
    private let (input, output) = (Pipe(), Pipe())
    private let watchdog: DispatchWorkItem

    var pid: pid_t { process.processIdentifier }
    var isRunning: Bool { process.isRunning }

    /// - Parameter deadline: far more than any of them takes on a busy Mac
    init(_ script: String, _ arguments: [String] = [], deadline: TimeInterval = 60) throws {
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", script, "zsh"] + arguments
        (process.standardInput, process.standardOutput) = (input, output)
        try process.run()
        let group = process.processIdentifier // Foundation gives each process one of its own
        watchdog = DispatchWorkItem { @Sendable in kill(-group, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + deadline, execute: watchdog)
    }

    /// For the first `read` in it
    func goOn() { try? input.fileHandleForWriting.close() }

    /// Until everybody who can say something has ended
    var lines: AsyncLineSequence<FileHandle.AsyncBytes> { output.fileHandleForReading.bytes.lines }

    /// macOS knows its number until Foundation has asked how it ended
    func waitUntilItIsGone() { process.waitUntilExit() }

    func end() {
        watchdog.cancel()
        kill(-pid, SIGKILL)
    }
}

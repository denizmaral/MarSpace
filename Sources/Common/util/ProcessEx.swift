import Foundation

/// How a process that was waited for ended
public enum ProcessEnd: Equatable, Sendable {
    case exited(Int32)
    case crashed(signal: Int32)
    case notStarted(String)
    /// It was stopped: nothing waits for it forever
    case tookTooLong
}

extension Process {
    /// - Parameter output: what the process writes to its standard output. It's read after the end: nothing that is longer than a pipe holds (64 KB)
    /// - Parameter deadline: the process is stopped after it
    public static func run(_ executable: URL, _ arguments: [String], output: Pipe? = nil, deadline: Duration) async -> ProcessEnd {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let output { process.standardOutput = output }
        let start = ContinuousClock.now
        let watchdog = Task.startUnstructured {
            try await Task.sleep(for: deadline)
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }
        let end: ProcessEnd = await withCheckedContinuation { continuation in
            process.terminationHandler = {
                continuation.resume(returning: $0.terminationReason == .exit ? .exited($0.terminationStatus) : .crashed(signal: $0.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .notStarted(error.localizedDescription))
            }
        }
        return end == .crashed(signal: SIGTERM) && ContinuousClock.now - start >= deadline ? .tookTooLong : end
    }
}

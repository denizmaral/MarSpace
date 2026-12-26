import Foundation

/// How a process that was waited for ended
public enum ProcessEnd: Equatable, Sendable {
    case exited(Int32)
    case crashed(signal: Int32)
    case notStarted(String)
    /// It was stopped: nothing waits for it forever
    case tookTooLong
}

/// What a process writes to its standard output, however much it is. A pipe holds 64 KB, then the process waits until somebody reads
public struct ProcessOutput {
    fileprivate let file: FileHandle

    /// The file loses its name at once: it's gone when nobody has it open anymore
    public init() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forUpdating: url)
        try FileManager.default.removeItem(at: url)
    }

    public func read() throws -> Data {
        try file.seek(toOffset: 0)
        return try file.readToEnd() ?? Data()
    }
}

extension Process {
    /// - Parameter output: has what the process wrote after the end
    /// - Parameter deadline: the process is stopped after it
    public static func run(_ executable: URL, _ arguments: [String], output: ProcessOutput? = nil, deadline: Duration) async -> ProcessEnd {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let output { process.standardOutput = output.file }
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

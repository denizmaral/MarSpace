import Foundation

/// How a process that was waited for ended
public enum ProcessEnd: Equatable, Sendable {
    case exited(Int32)
    /// By any signal, see ``isCrash``
    case signaled(Int32)
    case notStarted(String)
    /// It was stopped: nothing waits for it forever
    case tookTooLong
    /// It had ended before anybody watched it, and macOS then never tells how
    case unknown

    /// - Parameter waitStatus: as wait(2) has it: the signal in the lower seven bits, the exit code above the eighth
    init(waitStatus: Int32) {
        let signal = waitStatus & 0x7F
        self = signal == 0 ? .exited((waitStatus >> 8) & 0xFF) : .signaled(signal)
    }

    /// The signals for which sigaction(2) says "create core image", without SIGQUIT, which a person sends with a key. Everything else can be somebody's wish
    private static let crashes: Set<Int32> = [SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS]

    public var isCrash: Bool { if case .signaled(let signal) = self { Self.crashes.contains(signal) } else { false } }

    /// Waits for the end of a process that nobody here has started. The kernel tells how it ended to whoever may send it a signal
    ///
    /// - Parameter isTheOne: asked once nothing is missed anymore. A number that is free is given to another process
    public static func of(_ pid: pid_t, isTheOne: () -> Bool = { true }) async -> ProcessEnd {
        let queue = kqueue()
        defer { if queue >= 0 { close(queue) } }
        // The flags are UInt32 in the struct, and constants of two other types in the header
        let end = UInt32(bitPattern: Int32(truncatingIfNeeded: NOTE_EXIT)) | UInt32(truncatingIfNeeded: NOTE_EXITSTATUS)
        var event = unsafe kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: end, data: 0, udata: nil)
        guard unsafe kevent(queue, &event, 1, nil, 0, nil) == 0 else {
            // Only one answer says that it has ended. After any other one it is looked for, often enough that the user doesn't notice it after an update
            while errno != ESRCH, kill(pid, 0) == 0 { try? await Task.sleep(for: .milliseconds(100)) }
            return .unknown
        }
        guard isTheOne() else { return .unknown }
        await withCheckedContinuation { continuation in
            let source = DispatchSource.makeReadSource(fileDescriptor: queue, queue: .global())
            source.setCancelHandler { continuation.resume() } // Once, however often it's canceled
            source.setEventHandler { source.cancel() }
            source.resume()
        }
        return unsafe kevent(queue, nil, 0, &event, 1, nil) == 1 ? ProcessEnd(waitStatus: Int32(truncatingIfNeeded: event.data)) : .unknown
    }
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
                continuation.resume(returning: $0.terminationReason == .exit ? .exited($0.terminationStatus) : .signaled($0.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .notStarted(error.localizedDescription))
            }
        }
        return end == .signaled(SIGTERM) && ContinuousClock.now - start >= deadline ? .tookTooLong : end
    }
}

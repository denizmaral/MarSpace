import Foundation

/// How a process that was waited for ended
public enum ProcessEnd: Equatable, Sendable {
    case exited(Int32)
    /// By any signal, see ``isCrash``
    case signaled(Int32)
    case notStarted(String)
    /// It was stopped: nothing waits for it forever
    case tookTooLong

    /// - Parameter waitStatus: as wait(2) has it: the signal in the lower seven bits, the exit code above the eighth
    init(waitStatus: Int32) {
        let signal = waitStatus & 0x7F
        self = signal == 0 ? .exited((waitStatus >> 8) & 0xFF) : .signaled(signal)
    }

    /// The signals for which sigaction(2) says "create core image", without SIGQUIT, which a person sends with a key. Everything else can be somebody's wish
    private static let crashes: Set<Int32> = [SIGILL, SIGTRAP, SIGABRT, SIGEMT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS]

    public var isCrash: Bool { if case .signaled(let signal) = self { Self.crashes.contains(signal) } else { false } }

    /// What became of the wait for a process that nobody here has started
    public enum Answer: Equatable, Sendable {
        case ended(ProcessEnd)
        /// Before anybody watched it, and macOS then never tells how
        case hadEnded
        /// A number that is free is given to another process
        case isAnother
        /// It may still run. With the reason
        case failed(String)
    }

    /// The kernel tells how it ended to whoever may send it a signal
    ///
    /// - Parameter isTheOne: asked once nothing is missed anymore
    public static func of(_ pid: pid_t, isTheOne: () -> Bool) async -> Answer {
        let queue = kqueue()
        guard queue >= 0 else { return .failed(lastPosixError()) }
        defer { close(queue) }
        // The flags are UInt32 in the struct, and constants of two other types in the header
        let end = UInt32(bitPattern: Int32(truncatingIfNeeded: NOTE_EXIT)) | UInt32(truncatingIfNeeded: NOTE_EXITSTATUS)
        var event = unsafe kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT), fflags: end, data: 0, udata: nil)
        guard unsafe kevent(queue, &event, 1, nil, 0, nil) == 0 else {
            let error = errno
            return error == ESRCH ? .hadEnded : .failed(lastPosixError(error)) // Only one answer says that it has ended
        }
        guard isTheOne() else { return .isAnother }
        await withCheckedContinuation { continuation in
            let source = DispatchSource.makeReadSource(fileDescriptor: queue, queue: .global())
            source.setCancelHandler { continuation.resume() } // Once, however often it's canceled
            source.setEventHandler { source.cancel() }
            source.resume()
        }
        guard unsafe kevent(queue, nil, 0, &event, 1, nil) == 1 else { return .failed(lastPosixError()) }
        return unsafe .ended(ProcessEnd(waitStatus: Int32(truncatingIfNeeded: event.data)))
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
    /// Once it has ended
    public var end: ProcessEnd { terminationReason == .exit ? .exited(terminationStatus) : .signaled(terminationStatus) }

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
            process.terminationHandler = { continuation.resume(returning: $0.end) }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: .notStarted(error.localizedDescription))
            }
        }
        return end == .signaled(SIGTERM) && ContinuousClock.now - start >= deadline ? .tookTooLong : end
    }
}

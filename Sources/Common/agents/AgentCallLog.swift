import Darwin
import os

private let agentLogger = Logger(subsystem: aeroSpaceAppId, category: "agents")

/// A line in the log for each call of an agent, where it's served: in `marspace mcp`, and in MarSpace. Never the arguments, and nothing of the answer
public struct AgentCallLog: Sendable {
    private let cpuLimit: Duration?
    private let start = ContinuousClock.now
    private let cpuAtStart = processCpuTime()

    /// - Parameter cpuLimit: of the CPU time of this process, which is that of the call only where nothing else runs meanwhile. The time that passed has no limit: it says how
    ///   busy the Mac is. nil: the process does other things too, and the CPU time isn't in the line
    public init(cpuLimit: Duration?) { self.cpuLimit = cpuLimit }

    /// - Parameter command: nil: there is none with such a name. The name isn't told: it's what the agent wrote
    /// - Parameter client: it calls itself like this, so it can be anything: the log has only a hash of it, to tell two apart
    /// - Parameter failed: the log keeps the line then, with the reason in the details: the user asks why an agent can't do something when it's over
    public func end(_ command: CmdKind?, client: String, failed: Bool, _ details: String) {
        let duration = ContinuousClock.now - start
        let cpu = processCpuTime() - cpuAtStart
        let ofOurOwn = cpuLimit == nil ? "" : " cpuUs=\(cpu.microseconds)"
        let line = "agent command=\(command?.rawValue ?? "unknown") ms=\(duration.milliseconds)\(ofOurOwn) \(details) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
        if let cpuLimit, cpu > cpuLimit {
            agentLogger.error("slow: \(line, privacy: .public) client=\(client, privacy: .private(mask: .hash))")
        } else if failed {
            agentLogger.notice("failed: \(line, privacy: .public) client=\(client, privacy: .private(mask: .hash))")
        } else {
            agentLogger.debug("\(line, privacy: .public) client=\(client, privacy: .private(mask: .hash))")
        }
    }
}

/// Of all threads
private func processCpuTime() -> Duration { .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))) }

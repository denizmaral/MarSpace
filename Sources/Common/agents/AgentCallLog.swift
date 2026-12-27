import Darwin
import os

private let agentLogger = Logger(subsystem: aeroSpaceAppId, category: "agents")

/// A line in the log for each call of an agent, where it's served: in `marspace mcp`, and in MarSpace. Never the arguments, and nothing of the answer
public struct AgentCallLog: Sendable {
    /// Of our own work. The time that passed says how busy the Mac is
    private let cpuLimit: Duration
    private let start = ContinuousClock.now
    private let cpuAtStart = processCpuTime()

    public init(cpuLimit: Duration) { self.cpuLimit = cpuLimit }

    /// - Parameter command: nil: there is none with such a name. The name isn't told: it's what the agent wrote
    /// - Parameter client: it calls itself like this, so it can be anything: the log has only a hash of it, to tell two apart
    public func end(_ command: CmdKind?, client: String, _ details: String) {
        let duration = ContinuousClock.now - start
        let cpu = processCpuTime() - cpuAtStart
        let line = "agent command=\(command?.rawValue ?? "unknown") ms=\(duration.milliseconds) cpuUs=\(cpu.microseconds) \(details) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
        if cpu > cpuLimit {
            agentLogger.error("slow: \(line, privacy: .public) client=\(client, privacy: .private(mask: .hash))")
        } else {
            agentLogger.debug("\(line, privacy: .public) client=\(client, privacy: .private(mask: .hash))")
        }
    }
}

/// Of all threads
private func processCpuTime() -> Duration { .nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))) }

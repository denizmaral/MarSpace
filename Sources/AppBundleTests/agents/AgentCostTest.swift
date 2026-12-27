@testable import AppBundle
@testable import Common
import Darwin
import Foundation
import Testing

/// What an agent costs, against the same commands from a script (docs/rules/mcp.md). Only `./measure-mcp.sh` runs it: it needs an optimized build, and a minute without calls
@MainActor
@Suite(.serializedGlobally, .enabled(if: Clients.measured != nil))
struct AgentCostTest {
    init() { setUpWorkspacesForTests() }

    /// The commands that an agent begins with, and one that it may not use
    private let series = [["list-windows"], ["list-workspaces"], ["list-monitors"], ["list-apps"], ["list-windows"], ["close"]]
    private let rounds = 3

    @Test func testCosts() async throws {
        let clients = try #require(Clients.measured)
        try #require(runningAppBundle() == nil, "The debug app has the socket")
        for id in 1 ... 40 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: globalFocus.workspace.rootTilingContainer).titleForTest = "Window \(id) with a title of the usual length" }
        config.agentAccess = .look
        let listener = startUnixSocketServer()
        defer {
            listener.cancel()
            try? FileManager.default.removeItem(atPath: socketPath)
        }
        while !FileManager.default.fileExists(atPath: socketPath) { try await Task.sleep(for: .milliseconds(5)) }

        var load = [Double](repeating: 0, count: 3)
        unsafe getloadavg(&load, 3)
        print("COST macOS \(ProcessInfo.processInfo.operatingSystemVersionString), load \(load.lazy.map { "\(Int($0.rounded()))" }.joined(separator: " / ")), \(ProcessInfo.processInfo.activeProcessorCount) cores")
        _ = try await seriesOfAnAgent(clients.new) // The first one starts what the app starts once
        for round in 1 ... rounds {
            let agent = try await seriesOfAnAgent(clients.new)
            let script = try await seriesOfAScript(clients.new)
            print("COST b round \(round): agent \(agent), script \(script)")
            #expect(agent.client.instructions + agent.app.instructions <= script.client.instructions + script.app.instructions)
            for command in [["list-windows", "--all", "--count"], ["list-workspaces", "--focused"], ["workspace", "--help"]] {
                let (before, after) = try await (oneCommand(clients.base, command), oneCommand(clients.new, command))
                print("COST d round \(round): \(command.joined(separator: " ")): \(before) before, \(after) now")
            }
        }
        try await expectThatItWaitsWithoutDoingAnything(clients)
    }

    /// Beside a program that only waits. In an interval without anything for that one, there is nothing for ours either
    private func expectThatItWaitsWithoutDoingAnything(_ clients: Clients) async throws {
        let mcp = try Child(clients.new, ["mcp"])
        let control = try Child(clients.idleControl, [])
        _ = try await mcp.ask(McpMessage.call(id: 1, ["list-windows"]))
        _ = try await control.ask("ready?")
        try await Task.sleep(for: .seconds(10)) // The threads of the call end, 5 s after it
        var all = (mcp: Usage.none, control: Usage.none)
        var ownIntervals = 0
        for _ in 1 ... 12 {
            let before = (control: control.usage, mcp: mcp.usage) // In this order, and the other way round after it: what the control's interval has holds ours
            try await Task.sleep(for: .seconds(5))
            let ofMcp = mcp.usage - before.mcp
            let ofControl = control.usage - before.control
            if ofControl.isNothing && !ofMcp.isNothing { ownIntervals += 1 }
            all = (all.mcp + ofMcp, all.control + ofControl)
        }
        print("COST a idle for 60 s: mcp \(all.mcp), open sockets: \(mcp.openSockets), control \(all.control). Intervals of 5 s with something of its own: \(ownIntervals)")
        #expect(ownIntervals == 0)
        #expect(mcp.openSockets == 0) // So the app can't know of it
        _ = await (mcp.end(), control.end())
    }

    private struct Cost: CustomStringConvertible {
        let client: Usage
        let app: Usage
        var description: String { "\(client) + app \(app) = \(client + app)" }
    }

    private func seriesOfAnAgent(_ path: String) async throws -> Cost {
        let before = Usage(of: getpid())
        let child = try Child(path, ["mcp"])
        var calls: [String] = [] // The limits of AgentCallLog come from here
        for (id, command) in series.enumerated() {
            let (client, app) = (child.usage, Usage(of: getpid()))
            let answer = try await child.ask(McpMessage.call(id: id, command))
            #expect(answer.contains(#""id":\#(id),"#))
            calls.append("\(command[0]) \((child.usage - client).cpu.microseconds) + app \((Usage(of: getpid()) - app).cpu.microseconds)")
        }
        print("COST b CPU time of each call in µs: \(calls.joined(separator: ", "))")
        let client = await child.end()
        return Cost(client: client, app: Usage(of: getpid()) - before)
    }

    private func seriesOfAScript(_ path: String) async throws -> Cost {
        let before = Usage(of: getpid())
        var client = Usage.none
        for command in series {
            let name = try #require(AgentCall.of(command: command[0]))
            let variables = name.objects.map { formatVars(of: $0).lazy.map { "%{\($0.rawValue)}" }.joined(separator: " ") }
            let all = ["list-windows": ["--all"], "list-workspaces": ["--all"], "close": ["--window-id", "9999"]][command[0]] ?? []
            let child = try Child(path, command + all + (variables.map { ["--json", "--format", $0] } ?? []))
            client = await client + child.end()
        }
        return Cost(client: client, app: Usage(of: getpid()) - before)
    }

    /// The median of several, in one go
    private func oneCommand(_ path: String, _ command: [String]) async throws -> Usage {
        var all: [Usage] = []
        for _ in 0 ..< 7 { all.append(await (try Child(path, command)).end()) }
        return all.sorted { $0.instructions < $1.instructions }[all.count / 2]
    }
}

/// The binaries of `marspace`, from ./measure-mcp.sh
private struct Clients {
    let new: String
    /// From before the branch
    let base: String
    /// script/idle-control.swift
    let idleControl: String

    static let measured: Clients? = {
        let environment = ProcessInfo.processInfo.environment
        guard let new = environment["MEASURED_CLIENT"], let base = environment["MEASURED_CLIENT_BEFORE"], let control = environment["MEASURED_IDLE_CONTROL"] else { return nil }
        return Clients(new: new, base: base, idleControl: control)
    }()
}

private enum McpMessage {
    static func call(id: Int, _ command: [String]) -> String {
        #"{"jsonrpc":"2.0","id":\#(id),"method":"tools/call","params":{"name":"\#(command[0].replacing("-", with: "_"))","_meta":{"# +
            #""io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}"#
    }
}

private struct Usage: CustomStringConvertible {
    let instructions: UInt64
    let wakeUps: UInt64
    let peakMemory: UInt64
    let cpu: Duration

    var isNothing: Bool { instructions == 0 && wakeUps == 0 }
    static let none = Usage(instructions: 0, wakeUps: 0, peakMemory: 0, cpu: .zero)

    static func + (a: Usage, b: Usage) -> Usage {
        Usage(instructions: a.instructions + b.instructions, wakeUps: a.wakeUps + b.wakeUps, peakMemory: max(a.peakMemory, b.peakMemory), cpu: a.cpu + b.cpu)
    }

    static func - (a: Usage, b: Usage) -> Usage { Usage(instructions: a.instructions - b.instructions, wakeUps: a.wakeUps - b.wakeUps, peakMemory: a.peakMemory, cpu: a.cpu - b.cpu) }

    var description: String { "\(Double(instructions / 10000) / 100) M instructions, \(wakeUps) wake-ups, \(Double(peakMemory * 10 / 1_048_576) / 10) MB" }
}

extension Usage {
    /// Also of a process that ended and that nobody has waited for yet
    init(of pid: pid_t) {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            unsafe $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { unsafe proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        precondition(result == 0, "macOS doesn't tell what process \(pid) used")
        var unit = mach_timebase_info_data_t()
        unsafe mach_timebase_info(&unit)
        self.init(
            instructions: info.ri_instructions, wakeUps: info.ri_pkg_idle_wkups + info.ri_interrupt_wkups, peakMemory: info.ri_lifetime_max_phys_footprint,
            cpu: .nanoseconds(Int64((info.ri_user_time + info.ri_system_time) * UInt64(unit.numer) / UInt64(unit.denom))),
        )
    }
}

/// A process whose use can be asked after its end, which `Process` doesn't allow: it waits for it itself
private final class Child: Sendable {
    private let pid: pid_t
    private let input = Pipe()
    private let output = Pipe()

    init(_ path: String, _ arguments: [String]) throws {
        var actions: posix_spawn_file_actions_t?
        unsafe posix_spawn_file_actions_init(&actions)
        defer { unsafe posix_spawn_file_actions_destroy(&actions) }
        unsafe posix_spawn_file_actions_adddup2(&actions, input.fileHandleForReading.fileDescriptor, STDIN_FILENO)
        unsafe posix_spawn_file_actions_adddup2(&actions, output.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        unsafe posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        var attributes: posix_spawnattr_t?
        unsafe posix_spawnattr_init(&attributes)
        defer { unsafe posix_spawnattr_destroy(&attributes) }
        unsafe posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) // Else it had our end of the pipe, and its input never ended
        var argv = unsafe ([path] + arguments).map { unsafe strdup($0) } + [nil]
        defer { unsafe argv.forEach { unsafe free($0) } }
        var pid: pid_t = 0
        let error = unsafe posix_spawn(&pid, path, &actions, &attributes, &argv, environ)
        try #require(error == 0, "\(path) doesn't start")
        self.pid = pid
        try input.fileHandleForReading.close()
        try output.fileHandleForWriting.close()
    }

    var usage: Usage { Usage(of: pid) }

    /// - Returns: its next line
    @concurrent
    func ask(_ line: String) async throws -> String {
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        var answer = Data()
        while answer.last != UInt8(ascii: "\n") {
            let more = output.fileHandleForReading.availableData
            try #require(!more.isEmpty, "It ended")
            answer += more
        }
        return String(decoding: answer, as: UTF8.self)
    }

    /// Its input ends, and it's waited for
    @concurrent
    func end() async -> Usage {
        try? input.fileHandleForWriting.close()
        while !output.fileHandleForReading.availableData.isEmpty {}
        var info = unsafe siginfo_t()
        unsafe waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT)
        let usage = usage
        waitpid(pid, nil, 0)
        return usage
    }

    var openSockets: Int {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        let used = unsafe proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
        return files.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride).count { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }
    }
}

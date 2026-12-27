@testable import AppBundle
@testable import Common
import Darwin
import Foundation
import Testing

/// How much more instructions a start of `marspace` may need than before, as a part of what it needed: nothing, beyond what two series of the same client differ by. That was at most
/// 0.16 % in 12 comparisons, so twice as much (macOS 27.2.1, load 6 to 32, 2026-12-27). 15 symbols that dyld looks up are more than that
private let spread = 0.0032
/// Once, for the branch that brings the server and everything that `marspace` links for it: the owner accepted it for `workspace --help`, and only that, on 2026-12-27. It was +1.7 % in release
/// builds, and +1.30 to +1.36 % in four runs of `./measure-mcp.sh` (macOS 27.2.1)
private let acceptedForTheServer = 0.017

/// What an agent costs, against the same commands from a script (docs/rules/mcp.md). Only `./measure-mcp.sh` runs it: it needs an optimized build, and a minute without calls
@MainActor
@Suite(.serializedGlobally, .enabled(if: Clients.measured != nil))
struct AgentCostTest {
    init() { setUpWorkspacesForTests() }

    /// The commands that an agent begins with, and one that it may not use
    private var series: [[String]] { [["list-windows"], ["list-workspaces"], ["list-monitors"], ["list-apps"], ["list-windows"], refused] }
    private let refused = ["close"]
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
        }
        let bringsTheServer = try await Child(clients.base, ["mcp", "--help"]).end().exitCode != EXIT_CODE_ZERO
        for command in [["list-windows", "--all", "--count"], ["list-workspaces", "--focused"]] { try await expectThatItCostsNoMore(clients, command, accepted: 0) }
        try await expectThatItCostsNoMore(clients, ["workspace", "--help"], accepted: bringsTheServer ? acceptedForTheServer : 0)
        try await expectThatItWaitsWithoutDoingAnything(clients)
    }

    /// The least of many starts, by turns: whatever the Mac does meanwhile only adds to one
    private func expectThatItCostsNoMore(_ clients: Clients, _ command: [String], accepted: Double) async throws {
        var least = (before: UInt64.max, now: UInt64.max)
        for _ in 1 ... 25 {
            least.before = min(least.before, try await instructions(clients.base, command))
            least.now = min(least.now, try await instructions(clients.new, command))
        }
        let more = Double(least.now) / Double(least.before) - 1
        let limit = accepted + spread
        print("COST d \(command.joined(separator: " ")): \(least.before.millions) before, \(least.now.millions) now, \(more.percent) more. The limit: \(limit.percent)")
        #expect(more <= limit, "\(command)")
    }

    private func instructions(_ path: String, _ command: [String]) async throws -> UInt64 {
        let end = try await Child(path, command).end()
        try #require(end.exitCode == EXIT_CODE_ZERO && !end.output.isEmpty, "\(command) did nothing that could be measured")
        return end.usage.instructions
    }

    /// Beside a program that only waits. In an interval without anything for that one, there is nothing for ours either. The others say nothing, so it goes on until
    /// there were 25 s in a row that do: a timer of 20 s, which macOS may delay a little, is in them
    private func expectThatItWaitsWithoutDoingAnything(_ clients: Clients) async throws {
        let mcp = try Child(clients.new, ["mcp"])
        let control = try Child(clients.idleControl, [])
        #expect(try await mcp.ask(McpMessage.call(id: 1, ["list-windows"])).contains(#""isError":false"#))
        _ = try await control.ask("ready?")
        try await Task.sleep(for: .seconds(10)) // The threads of the call end, 5 s after it
        var all = (mcp: Usage.none, control: Usage.none)
        var (intervals, quiet, inARow, longestRow, own) = (0, 0, 0, 0, 0)
        var isSure: Bool { intervals >= 12 && longestRow >= 5 }
        while !isSure && intervals < 48 {
            let before = (control: control.usage, mcp: mcp.usage) // In this order, and the other way round after it: what the control's interval has holds ours
            try await Task.sleep(for: .seconds(5))
            let ofMcp = mcp.usage - before.mcp
            let ofControl = control.usage - before.control
            intervals += 1
            if ofControl.isNothing { quiet += 1 }
            inARow = ofControl.isNothing ? inARow + 1 : 0
            longestRow = max(longestRow, inARow)
            if ofControl.isNothing && !ofMcp.isNothing { own += 1 }
            all = (all.mcp + ofMcp, all.control + ofControl)
        }
        print("COST a idle: mcp \(all.mcp), open sockets: \(mcp.openSockets), control \(all.control)")
        print("COST a \(intervals) intervals of 5 s, \(quiet) of them quiet, \(longestRow) in a row. Quiet ones with something of its own: \(own)")
        #expect(isSure, "macOS had something for every program too often: this says nothing. Again when fewer log readers start")
        #expect(own == 0)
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
        var calls: [String] = [] // The limit of `marspace mcp` comes from here (`AgentCallLog`)
        var answers: [String] = []
        for (id, command) in series.enumerated() {
            let (client, app) = (child.usage, Usage(of: getpid()))
            answers.append(try await child.ask(McpMessage.call(id: id, command)))
            calls.append("\(command[0]) \((child.usage - client).cpu.microseconds) + app \((Usage(of: getpid()) - app).cpu.microseconds)")
        }
        print("COST b CPU time of each call in µs: \(calls.joined(separator: ", "))")
        let client = await child.end().usage
        let cost = Cost(client: client, app: Usage(of: getpid()) - before)
        for (id, (command, answer)) in zip(series, answers).enumerated() { // Now, since this process is the app: a search in 60 KB would count as its work
            // What isn't a tool yet is an error of the protocol
            #expect(answer.contains(#""id":\#(id),"#) && answer.contains(command == refused ? #""error":{"# : #""isError":false"#), "\(command)")
        }
        return cost
    }

    private func seriesOfAScript(_ path: String) async throws -> Cost {
        let before = Usage(of: getpid())
        var client = Usage.none
        for command in series {
            let name = try #require(AgentCall.of(command: command[0]))
            let variables = name.objects.map { formatVars(of: $0).lazy.map { "%{\($0.rawValue)}" }.joined(separator: " ") }
            let all = ["list-windows": ["--all"], "list-workspaces": ["--all"], "close": ["--window-id", "9999"]][command[0]] ?? []
            let child = try Child(path, command + all + (variables.map { ["--json", "--format", $0] } ?? []))
            let end = await child.end()
            #expect((end.exitCode == EXIT_CODE_ZERO) == (command != refused))
            client = client + end.usage
        }
        return Cost(client: client, app: Usage(of: getpid()) - before)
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

    var description: String { "\(instructions.millions), \(wakeUps) wake-ups, \(Double(peakMemory * 10 / 1_048_576) / 10) MB" }
}

extension UInt64 {
    fileprivate var millions: String { "\(Double(self / 10000) / 100) M instructions" }
}

extension Double {
    fileprivate var percent: String { "\((self * 10000).rounded() / 100) %" }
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

    struct End {
        let usage: Usage
        /// nil: a signal ended it
        let exitCode: Int32?
        let output: Data
    }

    /// Its input ends, and it's waited for
    @concurrent
    func end() async -> End {
        try? input.fileHandleForWriting.close()
        var rest = Data()
        while case let more = output.fileHandleForReading.availableData, !more.isEmpty { rest += more }
        var info = unsafe siginfo_t()
        unsafe waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT)
        let usage = usage
        waitpid(pid, nil, 0)
        return unsafe End(usage: usage, exitCode: info.si_code == CLD_EXITED ? info.si_status : nil, output: rest)
    }

    var openSockets: Int {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / MemoryLayout<proc_fdinfo>.stride)
        let used = unsafe proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, size)
        return files.prefix(Int(used) / MemoryLayout<proc_fdinfo>.stride).count { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }
    }
}

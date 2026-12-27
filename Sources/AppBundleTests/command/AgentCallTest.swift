@testable import AppBundle
@testable import Common
import Testing

struct AgentCallTest {
    /// A change of what agents can do is seen in a review
    @Test func testTheUseOfEveryCommand() {
        func names(_ isIt: (AgentUse) -> Bool) -> [String] { CmdKind.allCases.filter { isIt($0.agentUse) }.map(\.rawValue) }
        #expect(names { $0 == .look } == ["list-apps", "list-monitors", "list-windows", "list-workspaces"])
        #expect(names { $0 == .arrange } == [
            "balance-sizes", "flatten-workspace-tree", "focus", "focus-back-and-forth", "focus-monitor", "fullscreen", "join-with", "layout",
            "macos-native-fullscreen", "macos-native-minimize", "macos-native-unminimize", "move", "move-mouse", "move-node-to-monitor", "move-node-to-workspace",
            "move-workspace-to-monitor", "pin", "pop-out", "resize", "summon-workspace", "swap", "tile-floating-windows", "volume", "workspace",
            "workspace-back-and-forth", "workspace-layout",
        ])
        #expect(names { $0 == .close } == ["close"])
        #expect(names { $0 == .shortcuts } == ["config", "list-modes", "mode", "run-callback", "trigger-binding"])
        #expect(names { $0 == .listen } == ["subscribe"])
        #expect(names { if case .never = $0 { true } else { false } } == [
            "close-all-windows-but-current", "debug-windows", "echo", "enable", "eval", "exec-and-forget", "false", "list-exec-env-vars", "mcp", "reload-config",
            "search", "split", "test", "test-not", "true",
        ])
        #expect(AgentCall.all.map(\.command.rawValue) == names { $0 == .look })
    }

    /// They change nothing, so nobody has to be asked
    @Test func testWhatLooksIsReadOnly() throws {
        for call in AgentCall.all {
            let command = try #require(parsed(call.command.rawValue, []).cmdOrNil?.toCommand().cmdOrNil)
            #expect(command.isReadOnly, "\(call.command)")
        }
    }

    @Test func testTheArgumentsThatAgentsGive() throws {
        let windows = try #require(AgentCall.of(command: "list-windows"))
        #expect(windows.arguments.map(\.property) == ["focused", "monitor", "workspace", "pid", "app_bundle_id"])
        #expect(windows.objects == .window)
        #expect(windows.rules == ["Without any of focused, monitor, workspace, it means monitor (all).", "focused goes with no other argument."])
        #expect(windows.arguments.first { $0.property == "workspace" }?.form == .value(.list(of: .oneOf(["focused", "visible"], orElse: .workspaceName))))
        let monitors = try #require(AgentCall.of(command: "list-monitors"))
        #expect(monitors.arguments.map(\.form) == [.flagOrNo, .flagOrNo])
        #expect(monitors.rules == [])
        #expect(AgentCall.of(command: "no-such-command") == nil)
    }

    /// Everything that an agent, and the reader of a page, has to know. A flag that a page doesn't have isn't described anywhere
    @Test func testEveryFlagIsDescribedOnThePageOfItsCommand() throws {
        for (name, parser) in subcommandParsers {
            guard let texts = cmdTextsGenerated[name] else { continue } // A former name
            #expect(!texts.purpose.isEmpty, "\(name)")
            #expect(Set(texts.flags.keys) == Set(parser.flags), "\(name)")
            #expect(texts.flags.values.allSatisfy { !$0.isEmpty }, "\(name)")
        }
        #expect(Set(cmdPurposes.map(\.command)) == Set(CmdKind.allCases.map(\.rawValue)).subtracting([CmdKind.execAndForget.rawValue]))
        let windows = try #require(AgentCall.of(command: "list-windows"))
        #expect(windows.purpose.hasPrefix("Print windows that satisfy conditions. Begin here: "))
        #expect(windows.arguments.first { $0.property == "pid" }?.description.hasPrefix("Filter results") == true)
    }

    @Test func testWhatIsWrittenForAnAgent() throws {
        for args in [[], ["--pid", "7"], ["--monitor", "all"]] {
            let args = try #require(parsed("list-windows", args).cmdOrNil as? ListWindowsCmdArgs)
            #expect(args.filteringFlags.monitors == [.all])
            #expect(args.json)
            #expect(args.format.compactMap { if case .interVar(.formatVar(let variable)) = $0 { variable } else { nil } } == formatVars(of: .window))
            #expect(args.commonState.missingValuesAreNull)
        }
        let focused = try #require(parsed("list-windows", ["--focused"]).cmdOrNil as? ListWindowsCmdArgs)
        #expect(focused.filteringFlags.monitors == [])
        #expect(!(parseCmdArgs(["list-windows", "--focused"]).cmdOrNil?.commonState.missingValuesAreNull ?? true))
    }

    /// The parser would take all of them
    @Test(arguments: [("list-windows", ["--all"]), ("list-windows", ["--focused", "--count"]), ("list-windows", ["--focused", "--json"]), ("list-apps", ["--format", "a"])])
    func testWhatAgentsCantGive(_ command: String, _ args: [String]) {
        #expect(parseCmdArgs(([command] + args).slice).cmdOrNil != nil)
        let flag = args.last { $0.isCliDashFlag }
        #expect(parsed(command, args).failure == "'\(flag ?? "")' isn't an argument for agents")
    }

    @Test func testTheParserRefusesTheRest() {
        #expect(parsed("list-windows", ["--foo"]).failure == "ERROR: Unknown flag '--foo'")
        #expect(parsed("list-windows", ["--focused", "--pid", "7"]).failure == "ERROR: --focused is incompatible with --pid")
        #expect(parsed("list-workspaces", ["--monitor", "nothing"]).failure?.contains("Can't convert 'nothing' to <monitor-id>") == true)
    }

    @Test(arguments: [
        ("list-windows --workspace A focused visible B --monitor 1", ["A", "B"]), ("list-windows --workspace focused", []), ("list-windows --app-bundle-id A --monitor all", []),
        ("workspace A", ["A"]), ("workspace next", []), ("workspace -- B", ["B"]), ("move-node-to-workspace --window-id 1 B", ["B"]), ("summon-workspace C", ["C"]),
        ("layout --workspace D --root tiles", ["D"]), ("balance-sizes --workspace E", ["E"]), ("volume set 5", []),
    ])
    func testTheNamedWorkspaces(_ commandLine: String, _ names: [String]) {
        #expect(parseCmdArgs(commandLine.split(separator: " ").map(String.init).slice).cmdOrNil?.workspaceNames == names, "\(commandLine)")
    }

    private func parsed(_ command: String, _ args: [String]) -> ParsedCmd<any CmdArgs> { AgentCall.of(command: command)?.parse(args) ?? .failure("no command", 1) }
}

extension ParsedCmd {
    fileprivate var failure: String? { if case .failure(let failure) = self { failure.msg } else { nil } }
}

extension SubCommandParserProtocol {
    fileprivate var flags: [String] { T.parser.names.map(\.rawValue).filter(\.isCliDashFlag) }
}

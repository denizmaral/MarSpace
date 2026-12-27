@testable import AppBundle
@testable import Common
import Foundation
import Testing

/// What the parsers make of each command line of test-fixtures/parsed-arguments.txt: the value, or the text of the refusal. The lines were recorded before the
/// arguments declared themselves, from the parsers that had their conditions as closures: tests that are made from the declarations can't tell that one was forgotten.
///
/// A line without an answer gets it from the next run, which fails then. So write new command lines into the file, or take the answers of old ones away, on purpose
/// only: `sed -i '' 's/ => .*//' test-fixtures/parsed-arguments.txt` records all of them again. The diff shows what changes for the users of the command line
struct ParsedArgumentsRecordingTest {
    private static let file = projectRoot.appending(path: "test-fixtures/parsed-arguments.txt")
    private static let separator = " => "

    @Test func testTheParsersAnswerAsRecorded() throws {
        let lines = try Self.recordedLines()
        #expect(lines.count > CmdKind.allCases.count) // A file without lines would pass
        let differences = lines.compactMap { line -> String? in
            let answer = Self.record(Self.commandLine(of: line))
            return answer == line || !line.contains(Self.separator) ? nil : "recorded: \(line)\n     now: \(answer)"
        }
        #expect(differences.isEmpty, "\(differences.count) of \(lines.count) differ:\n\(differences.prefix(40).joined(separator: "\n"))")
    }

    /// A new command, flag or value belongs to the recording
    @Test func testEveryCommandLineIsRecorded() throws {
        let lines = try Self.recordedLines()
        let known = Set(lines.map(Self.commandLine))
        let missing = CommandLines.all.filter { !known.contains($0) }
        let unanswered = lines.filter { !$0.contains(Self.separator) }
        if missing.isEmpty && unanswered.isEmpty { return }
        let recorded = lines.map { $0.contains(Self.separator) ? $0 : Self.record($0) } + missing.map(Self.record)
        try (recorded.joined(separator: "\n") + "\n").write(to: Self.file, atomically: true, encoding: .utf8)
        Issue.record("Recorded \(missing.count) new command lines and \(unanswered.count) without an answer in \(Self.file.path): check them and commit them")
    }

    private static func recordedLines() throws -> [String] { try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init) }
    private static func commandLine(of line: String) -> String { line.range(of: separator).map { String(line[..<$0.lowerBound]) } ?? line }

    /// The recording says nothing about a rule that no line runs into. The parsers of former names are asked too, for the rules that they go by
    @Test func testEveryRuleRefusesARecordedLine() throws {
        let lines = try Self.recordedLines().map { Self.commandLine(of: $0).split(separator: " ").map(String.init).slice }
        for (name, parser) in subcommandParsers.sorted(by: { $0.key < $1.key }) {
            let ofTheCommand = lines.filter { $0.first == name }.map { $0.slice(1...).orDie() }
            #expect(try parser.rulesWithoutALine(ofTheCommand) == [], "\(name)")
        }
    }

    /// Such an argument is never given: the rule would refuse too much, or have a part that does nothing. No line shows that
    @Test func testTheRulesNameOnlyWhatTheirCommandDeclares() {
        for (name, parser) in subcommandParsers { #expect(parser.undeclaredNamesInRules == [], "\(name)") }
    }

    private static func record(_ commandLine: String) -> String {
        let answer = switch parseCmdArgs(commandLine.split(separator: " ").map(String.init).slice) {
            case .cmd(let args): recordedText(of: args)
            case .help: "help"
            case .failure(let failure): "refused (\(failure.exitCode)): \(failure.msg.replacing("\n", with: "\\n"))"
        }
        return commandLine + separator + answer
    }
}

/// The value with all that it consists of. Not `description`: that of parsed arguments is the command line. What is empty (nil, false, no elements) isn't in it
private func recordedText(of value: Any) -> String {
    if let regex = value as? CaseInsensitiveRegex { return "regex(\(regex.origin))" }
    let mirror = Mirror(reflecting: value)
    switch mirror.displayStyle {
        case .struct:
            let fields = mirror.children.compactMap { child -> String? in
                guard let name = child.label, !isLeftOut(child.value) else { return nil }
                return "\(name)=\(recordedText(of: child.value))"
            }
            return fields.isEmpty && mirror.children.isEmpty ? "\(value)" : "\(mirror.subjectType)(\(fields.joined(separator: " ")))"
        case .enum, .optional:
            guard let payload = mirror.children.first else { return "\(value)" }
            return "\(payload.label ?? "case")(\(recordedText(of: payload.value)))"
        case .collection: return "[\(mirror.children.lazy.map { recordedText(of: $0.value) }.joined(separator: ", "))]"
        case .set: return "[\(mirror.children.map { recordedText(of: $0.value) }.sorted().joined(separator: ", "))]"
        case .tuple: return mirror.children.lazy.map { recordedText(of: $0.value) }.joined(separator: ", ")
        default: return "\(value)"
    }
}

private func isLeftOut(_ value: Any) -> Bool {
    if value is EquatableNoop<StrArrSlice> || value is EquatableNoop<GivenArgs> { return true } // The command line itself
    if let state = value as? CmdArgsCommonState { return state == CmdArgsCommonState([]) }
    if let bool = value as? Bool { return !bool && !(Mirror(reflecting: value).displayStyle == .optional) }
    let mirror = Mirror(reflecting: value)
    return switch mirror.displayStyle {
        case .optional, .collection, .set: mirror.children.isEmpty
        default: false
    }
}

extension Argument {
    fileprivate var named: NamedArgument<Root>? {
        switch self {
            case .named(let argument): argument
            case .position: nil
        }
    }
}

extension ArgRule {
    fileprivate var names: [ArgName] {
        switch self {
            case .atLeastOne(let names, let agentsMean): names + [agentsMean?.name].filterNotNil()
            case .atMostOne(let names): names
            case .needs(let argument, let other), .excludes(let argument, let other): [argument.name, other.name]
            case .alone(let name, let exceptions, _): [name] + exceptions
            case .single(let name, let other): [name, other]
        }
    }
}

extension SubCommandParserProtocol {
    fileprivate var undeclaredNamesInRules: Set<ArgName> { Set(rules.flatMap(\.names)).subtracting(T.parser.names) }

    fileprivate func commandLines(_ name: String) -> [String] {
        let kind = T.info.kind
        let named = T.parser.arguments.compactMap(\.named)
        let flags = named.map(\.name.rawValue).sorted() + named.compactMap(\.otherSpelling)
        let positions = CommandLines.positionalArgs(of: kind)
        var lines: [String] = []
        let alone: [String] = flags.flatMap { flag in CommandLines.values(of: flag).map { "\(flag) \($0)" } }
        lines += alone.map { "\($0) -h" }
        for flags in [""] + alone + flags.map({ "\($0) \($0)" }) + ["-h", "--no-such-flag"] {
            lines += [flags, "\(flags) --"]
            for position in positions { lines += ["\(flags) \(position)", "\(position) \(flags)", "\(flags) -- \(position)"] }
        }
        for (index, first) in flags.enumerated() {
            for second in flags[(index + 1)...] {
                for one in CommandLines.goodValues(of: first) {
                    for other in CommandLines.goodValues(of: second) {
                        let pair = "\(first) \(one) \(second) \(other)"
                        lines.append(pair)
                        for position in positions { lines += ["\(pair) \(position)", "\(pair) -- \(position)"] }
                    }
                }
            }
        }
        var seen: Set<String> = []
        return lines.map { "\(name) \($0)".split(separator: " ").joined(separator: " ") }.filter { seen.insert($0).inserted }
    }

    fileprivate func rulesWithoutALine(_ lines: [StrArrSlice]) throws -> [String] {
        let args = try #require(lines.lazy.compactMap { _parse($0).cmdOrNil }.first) // Which one doesn't matter, the rules look at the words
        return rules.filter { rule in
            !lines.contains { parseSpecificCmdArgs(args, $0, rules: []).cmdOrNil != nil && parseSpecificCmdArgs(args, $0, rules: [rule]).cmdOrNil == nil }
        }.map { "\($0)" }
    }
}

/// Command lines for everything that the commands declare: each flag, each pair of flags, both with each kind of positional argument, and with and without `--`
private enum CommandLines {
    static var all: [String] {
        subcommandParsers.sorted { $0.key < $1.key }.flatMap { $0.value.commandLines($0.key) }
    }

    fileprivate static func goodValues(of flag: String) -> [String] { samples[flag]?.good ?? [""] }
    fileprivate static func values(of flag: String) -> [String] { samples[flag].map { $0.good + $0.bad } ?? [""] }

    /// Of the flags that take a value. Bad: what is refused, or what isn't a value of the flag
    private static let samples: [String: (good: [String], bad: [String])] = [
        "--app-bundle-id": (["com.example.app"], [""]),
        "--app-id": (["com.example.app"], [""]),
        "--boundaries": (["workspace", "all-monitors-outer-frame"], ["", "nothing"]),
        "--boundaries-action": (["stop", "wrap-around-all-monitors", "create-implicit-container"], ["", "fail", "wrap-around-the-workspace", "nothing"]),
        "--dfs-index": (["0"], ["", "-1", "nothing"]),
        "--empty": (["", "no"], ["yes"]),
        "--focused": (["", "no"], ["yes"]),
        "--format": (["%{app-name}", "a%{app-name}", "%{app-name}%{right-padding}"], ["", "%{nothing}"]),
        "--get": (["name"], [""]),
        "--macos-native-hidden": (["", "no"], ["yes"]),
        "--mode": (["main"], [""]),
        "--monitor": (["all", "focused mouse 1"], ["", "0", "nothing", "nothing all"]),
        "--mouse": (["", "no"], ["yes"]),
        "--pid": (["7"], ["", "nothing"]),
        "--visible": (["", "no"], ["yes"]),
        "--window-id": (["7"], ["", "-7", "nothing"]),
        "--workspace": (["A", "focused visible A"], ["", "next", "_A", "_A visible"]),
    ]

    /// Each kind of value that the command takes, and one that it doesn't
    fileprivate static func positionalArgs(of kind: CmdKind) -> [String] {
        switch kind {
            case .echo: ["text", "%{window-id} text", "%{nothing}", "-a --b"]
            case .enable: ["on", "off", "toggle", "nothing"]
            case .eval: ["text", "text more"]
            case .focus: ["left", "up", "dfs-next", "dfs-prev", "nothing"]
            case .focusMonitor, .moveNodeToMonitor, .moveWorkspaceToMonitor: ["left", "next", "main", "secondary 2", "main left", "0", "next left", "0 left", "0 main"]
            case .fullscreen, .macosNativeFullscreen: ["on", "off", "toggle", "on off"]
            case .joinWith, .move: ["left", "down", "next"]
            case .layout: ["tiles", "tiling", "floating", "floating tiling", "h_tiles v_accordion", "horizontal", "vertical tiling", "list h_list v_list", "tiles nothing", "nothing tiles"]
            case .mode: ["main", "main more", "-main"]
            case .moveMouse: ["window-lazy-center", "window-force-center", "monitor-lazy-center", "monitor-force-center", "nothing"]
            case .moveNodeToWorkspace, .workspace: ["A", "next", "prev", "focused", "A B"]
            case .pin, .popOut: ["on", "off", "toggle"]
            case .resize:
                [
                    "width 50", "smart +50", "smart-opposite -50", "height -nothing", "height 1/3", "width 1/3 33% 3/3", "width 0/3", "width 4/3", "width 1/3 50", "width +1/3",
                    "width 1/9 2/9 3/9 4/9 5/9 6/9 7/9 8/9 9/9", "width", "nothing 50", "width nothing", "width 50 50", "-50",
                ]
            case .runCallback: ["on-window-detected", "on-focus-changed", "on-focused-monitor-changed", "nothing"]
            case .split: ["horizontal", "vertical", "opposite", "nothing"]
            case .subscribe: ["focus-changed", "focus-changed mode-changed", "focus-changed focus-changed", "nothing", "focus-changed nothing", "nothing focus-changed", "focus-changed focus-changed nothing"]
            case .summonWorkspace: ["A", "next", "A B"]
            case .swap: ["left", "dfs-next", "nothing"]
            case .test, .testNot: ["%{app-name} = a", "%{app-name} ~= a", "%{app-name} a a", "a = a", "%{app-name} = %{app-name}", "%{nothing} = a", "%{app-name} =", "%{app-name}"]
            case .triggerBinding: ["alt-a", "alt-a more", "-a"]
            case .volume: ["up", "down", "mute-toggle", "mute-on", "mute-off", "set 0", "set 100", "set 101", "set -1", "set nothing", "set", "up down", "nothing"]
            case .workspaceLayout: ["tiling", "tiling scrolling floating", "nothing", "tiling nothing", "nothing tiling"]
            case .balanceSizes, .close, .closeAllWindowsButCurrent, .config, .debugWindows, .execAndForget, ._false, .flattenWorkspaceTree, .focusBackAndForth, .listApps,
                 .listExecEnvVars, .listModes, .listMonitors, .listWindows, .listWorkspaces, .macosNativeMinimize, .macosNativeUnminimize, .mcp, .reloadConfig, .search, .tileFloatingWindows, ._true,
                 .workspaceBackAndForth:
                ["nothing"]
        }
    }
}

/// What an agent can write into the call of a command, and what is written for it. All of it comes from the declarations of the arguments: the tools show it
/// (`Tool` in `Mcp`), and the app goes by it, whoever sends the call (`AgentGate`)
public struct AgentCall: Sendable {
    public let command: CmdKind
    /// What it does
    public let purpose: String
    /// Those that an agent can give
    public let arguments: [AgentArgument]
    /// What they need of each other
    public let rules: [String]
    /// What the answer lists. nil: it's a text
    public let objects: AeroObjKind?
    /// Ahead of the arguments of the agent: how the answer looks
    fileprivate let output: [String]
    fileprivate let defaults: [(ofAll: [ArgName], words: [String])]
    fileprivate let given: @Sendable (StrArrSlice) -> ParsedCmd<GivenArgs>
    fileprivate let parser: @Sendable (StrArrSlice) -> ParsedCmd<any CmdArgs>

    /// The commands that are tools
    public static let all: [AgentCall] = CmdKind.allCases.filter { AgentAccess.canAllow($0.agentUse) }.compactMap { subcommandParsers[$0.rawValue]?.agentCall }

    /// - Parameter name: a former one too
    public static func of(command name: String) -> AgentCall? { subcommandParsers[name]?.agentCall }

    /// Like the command line of everybody else, after what an agent can't give is refused, and what it doesn't have to give is filled in
    /// - Parameter args: without the name of the command
    public func parse(_ args: [String]) -> ParsedCmd<any CmdArgs> {
        given(args.slice).flatMap { given in
            let own = Set(arguments.map(\.name))
            if let other = given.keys.filter({ !own.contains($0) }).map(\.rawValue).min() {
                return .failure("\(other.singleQuoted) isn't an argument for agents", EXIT_CODE_TWO)
            }
            let missing = defaults.filter { $0.ofAll.allSatisfy { given[$0] == nil } }.flatMap(\.words)
            return parser((output + missing + args).slice).map { parsed in
                var parsed = parsed
                parsed.commonState.missingValuesAreNull = true
                return parsed
            }
        }
    }
}

/// An argument as an agent gives it
public struct AgentArgument: Sendable {
    let name: ArgName
    public let form: ArgForm
    public let isRequired: Bool
    public let description: String

    public var word: String { name.rawValue }
    public var property: String { name.property }
}

extension ArgName {
    /// Its name in the arguments of a tool
    fileprivate var property: String { rawValue.removePrefix("--").replacing("-", with: "_") }
}

extension CmdArgs {
    /// The workspaces that are named in the arguments, in whichever of them
    public var workspaceNames: [String] {
        let given = commonState.given.value
        return Self.parser.arguments.flatMap { argument -> [String] in
            switch argument {
                case .named(let named):
                    guard case .value(let form) = named.form, let words = given[named.name] else { return [] }
                    return form.workspaceNames(in: words)
                case .position(let position):
                    return position.alternatives.flatMap { $0.value.form.workspaceNames(in: given[$0.name] ?? []) }
            }
        }
    }
}

extension SubCommandParserProtocol {
    fileprivate var agentCall: AgentCall {
        let texts = cmdTextsGenerated[T.info.kind.rawValue]
        let named = T.parser.arguments.compactMap { if case .named(let argument) = $0 { argument } else { nil } }
        let offered = named.compactMap { argument -> AgentArgument? in
            guard case .ordinary = argument.role else { return nil }
            return AgentArgument(name: argument.name, form: argument.form, isRequired: argument.isRequired, description: texts?.flags[argument.name.rawValue] ?? "")
        }
        let names = Set(offered.map(\.name))
        return AgentCall(
            command: T.info.kind,
            purpose: [texts?.purpose.appending("."), texts?.forAgents].filterNotNil().joined(separator: " "),
            arguments: offered,
            rules: rules.compactMap { $0.sentence(for: names) },
            objects: (T.self as? any ListCmdArgs.Type)?.objects,
            output: named.flatMap { argument -> [String] in
                guard case .output(let words?) = argument.role else { return [] }
                return [argument.name.rawValue] + words
            },
            defaults: rules.compactMap { rule in
                guard case .atLeastOne(let names, let given?) = rule else { return nil }
                return (names, [given.name.rawValue] + (given.words ?? []))
            },
            given: _given,
            parser: parse,
        )
    }
}

extension ArgRule {
    /// - Parameter offered: the arguments that an agent can give
    /// - Returns: nil if the rule says nothing about them
    fileprivate func sentence(for offered: Set<ArgName>) -> String? {
        func all(_ names: [ArgName]) -> [String] { names.filter(offered.contains).map(\.property) }
        func text(_ argument: Given) -> String { argument.name.property + (argument.words.map { " (\($0.joined(separator: ", ")))" } ?? "") }
        switch self {
            case .atLeastOne(let names, let agentsMean):
                let names = all(names).joined(separator: ", ")
                guard !names.isEmpty else { return nil }
                return agentsMean.map { "Without any of \(names), it means \(text($0))." } ?? "At least one of \(names) is needed."
            case .atMostOne(let names):
                let names = all(names)
                return names.count > 1 ? "At most one of \(names.joined(separator: ", "))." : nil
            case .needs(let argument, let other):
                return offered.isSuperset(of: [argument.name, other.name]) ? "\(text(argument)) needs \(text(other))." : nil
            case .excludes(let argument, let other):
                return offered.isSuperset(of: [argument.name, other.name]) ? "\(text(argument)) doesn't go with \(text(other))." : nil
            case .alone(let name, let exceptions, _):
                guard offered.contains(name), offered.count > 1 else { return nil }
                let exceptions = all(exceptions)
                return "\(name.property) goes with no other argument" + (exceptions.isEmpty ? "." : ", except \(exceptions.joined(separator: ", ")).")
            case .single(let name, let other):
                return offered.isSuperset(of: [name, other]) ? "With \(name.property), \(other.property) has one value." : nil
        }
    }
}

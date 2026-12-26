public func parseCmdArgs(_ args: StrArrSlice) -> ParsedCmd<any CmdArgs> {
    let subcommand = String(args.first ?? "")
    if subcommand.isEmpty {
        return .failure("Can't parse empty string command", EXIT_CODE_TWO)
    }
    if let subcommandParser: any SubCommandParserProtocol = subcommandParsers[subcommand] {
        return subcommandParser.parse(args: args.slice(1...).orDie())
    } else {
        return .failure("Unrecognized subcommand '\(subcommand)'", EXIT_CODE_TWO)
    }
}

public protocol CmdArgs:
    Withable,
    Equatable,
    CustomStringConvertible,
    AeroAny,
    Sendable
{
    associatedtype ExitCodeType: ExitCode = BinaryExitCode
    static var parser: CmdParser<Self> { get }
    var commonState: CmdArgsCommonState { get set }
}

public struct CmdArgsCommonState: Withable, Equatable, Sendable {
    let rawArgsForStrRepr: EquatableNoop<StrArrSlice>
    var windowId: OpaqueWindowId? = nil
    var workspaceName: WorkspaceName? = nil
    public var explicitStdinFlag: Bool? = nil
    /// The arguments that were written, with their words
    var given: EquatableNoop<GivenArgs> = .init([:])
    /// An agent reads the answer: a value that is missing is null for it. A person or a script gets a text, e.g. `NULL-WORKSPACE`
    public var missingValuesAreNull = false

    public init(_ raw: StrArrSlice) { rawArgsForStrRepr = .init(raw) }
}

extension CmdArgs {
    public static var info: CmdStaticInfo { Self.parser.info }

    public var windowId: OpaqueWindowId? {
        get { commonState.windowId }
        set(value) { commonState.windowId = value }
    }

    public var workspaceName: WorkspaceName? {
        get { commonState.workspaceName }
        set(value) { commonState.workspaceName = value }
    }

    public var failExitCode: Int32 { ExitCodeType.fail.rawValue }

    public func equals(_ other: any CmdArgs) -> Bool { // My brain is cursed with Java
        (other as? Self).flatMap { self == $0 } ?? false
    }

    public var description: String {
        switch Self.info.kind {
            case .execAndForget:
                CmdKind.execAndForget.rawValue + " " + (self as! ExecAndForgetCmdArgs).bashScript
            default:
                ([Self.info.kind.rawValue] + commonState.rawArgsForStrRepr.value.toArray()).joinArgs()
        }
    }
}

/// What the command takes. `parseSpecificCmdArgs` goes by it
public struct CmdParser<Root>: Sendable {
    let info: CmdStaticInfo
    let arguments: [Argument<Root>]
    let rules: [ArgRule]

    init(kind: CmdKind, help: String, arguments: [Argument<Root>] = [], rules: [ArgRule] = []) {
        self.info = CmdStaticInfo(help: help, kind: kind)
        self.arguments = arguments
        self.rules = rules
    }

    func named(_ word: String) -> NamedArgument<Root>? {
        for case .named(let argument) in arguments where argument.name.rawValue == word || argument.otherSpelling == word { return argument }
        return nil
    }

    var positions: [Position<Root>] {
        arguments.compactMap { if case .position(let position) = $0 { position } else { nil } }
    }

    /// Of all arguments, in the order of their declarations
    var names: [ArgName] {
        arguments.flatMap { argument in
            switch argument {
                case .named(let named): [named.name]
                case .position(let position): position.alternatives.map(\.name)
            }
        }
    }

    var requiredNames: [ArgName] {
        arguments.compactMap { if case .named(let argument) = $0, argument.isRequired { argument.name } else { nil } }
    }

    /// As the texts call it: a flag by its name, a positional argument by what can be written there
    func label(of name: ArgName) -> String {
        positions.lazy.flatMap(\.alternatives).first { $0.name == name }?.value.placeholder ?? name.rawValue
    }
}

public struct CmdStaticInfo: Equatable, Sendable {
    public let help: String
    public let kind: CmdKind

    public init(
        help: String,
        kind: CmdKind,
    ) {
        self.help = help
        self.kind = kind
    }
}

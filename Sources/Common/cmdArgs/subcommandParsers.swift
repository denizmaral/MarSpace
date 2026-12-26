let subcommandParsers: [String: any SubCommandParserProtocol] = initSubcommands()

protocol SubCommandParserProtocol<T>: Sendable {
    associatedtype T where T: CmdArgs
    /// Those that this parser goes by
    var rules: [ArgRule] { get }
    var _parse: @Sendable (StrArrSlice) -> ParsedCmd<T> { get }
    /// What is written, whatever the rules say about it
    var _given: @Sendable (StrArrSlice) -> ParsedCmd<GivenArgs> { get }
}

extension SubCommandParserProtocol {
    @Sendable func parse(args: StrArrSlice) -> ParsedCmd<any CmdArgs> { _parse(args).map(id) }
}

struct SubCommandParser<T: CmdArgs>: SubCommandParserProtocol {
    /// A closure and not a function of the struct: the compiler makes one for each command then. With one for all of them the client is 0.7 of 3.8 MB smaller, but it looks the
    /// types of the command up while it reads: `list-windows --all --count` needs 0.6 % more instructions, and a refusal 3 % (medians of 3 x 7 calls each, on 2026-12-27)
    let _parse: @Sendable (StrArrSlice) -> ParsedCmd<T>
    let _given: @Sendable (StrArrSlice) -> ParsedCmd<GivenArgs>
    /// A former name of the command takes what this rule of the command refuses
    private let exception: ArgRule?

    /// - Parameter finish: what the declarations of the command don't say, e.g. an alias that is spelled out
    init(_ raw: @escaping @Sendable (StrArrSlice) -> T, without exception: ArgRule? = nil, _ finish: @escaping @Sendable (T) -> ParsedCmd<T> = { .cmd($0) }) {
        self.exception = exception
        _parse = { args in parseSpecificCmdArgs(raw(args), args, rules: Self.rules(without: exception)).flatMap(finish) }
        _given = { args in parseSpecificCmdArgs(raw(args), args, rules: []).map(\.commonState.given.value) }
    }

    var rules: [ArgRule] { Self.rules(without: exception) }

    /// Not a stored property: the parsers of all commands are made at the start, and only one is used
    private static func rules(without exception: ArgRule?) -> [ArgRule] { T.parser.rules.filter { $0 != exception } }
}

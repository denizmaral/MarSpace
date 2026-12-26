/// A command that prints a list of objects, each on a line as the format says, as JSON, or only their number
public protocol ListCmdArgs: CmdArgs {
    static var objects: AeroObjKind { get }
    static var defaultFormat: [InterToken<InterVar>] { get }
    /// As the user wrote it. Empty: there is none
    var _format: [InterToken<InterVar>] { get set }
    var outputOnlyCount: Bool { get set }
    var json: Bool { get set }
}

extension ListCmdArgs {
    public var format: [InterToken<InterVar>] { _format.isEmpty ? Self.defaultFormat : _format }
}

extension [ArgName] {
    /// How the lists are printed, whatever is in them
    static let ofTheOutput: Self = [.format, .count, .json]
}

extension Argument where Root: ListCmdArgs {
    static var output: [Self] {
        [format, .flag(.count, \.outputOnlyCount, role: .output(forAgents: nil)), .flag(.json, \.json, role: .output(forAgents: []))]
    }

    private static var format: Self {
        var value: ArgValue<[InterToken<InterVar>]> = .interpolatedText("<output-format>")
        value.hint = "Possible variables:\n" + getAvailableInterVars(for: Root.objects).joined(separator: "\n").prependLines("  ")
        let all = formatVars(of: Root.objects).lazy.map { "%{\($0.rawValue)}" }.joined(separator: " ")
        return .option(.format, \._format, value, role: .output(forAgents: [all]))
    }
}

extension [ArgRule] {
    static let ofTheOutput: Self = [.atMostOne([.count, .format]), .atMostOne([.count, .json])]
}

extension SubCommandParser where T: ListCmdArgs {
    /// - Parameter expandAliases: spells out what an alias stands for
    init(list raw: @escaping @Sendable (StrArrSlice) -> T, _ expandAliases: @escaping @Sendable (T) -> T = { $0 }) {
        self.init(raw) { args in
            if args.json, let message = args._format.whyNotInJson { return .failure([message]) }
            return .cmd(expandAliases(args))
        }
    }
}

extension [InterToken<InterVar>] {
    /// nil: the variables can be the fields of an object
    fileprivate var whyNotInJson: String? {
        for token in self {
            switch token {
                case .interVar(.plainInterVar(.rightPadding)):
                    return "%{right-padding} interpolation variable is not allowed when --json is used"
                case .interVar: break // skip
                case .literal(let literal):
                    if literal.contains(where: { $0 != " " }) {
                        return "Only interpolation variables and spaces are allowed in '--format' when '--json' is used"
                    }
            }
        }
        return nil
    }
}

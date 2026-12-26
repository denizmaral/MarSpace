public struct TestCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .test,
        help: test_help_generated,
        // Design question: Does --window-id flag compare window ids or checks the conditions against the specified window?
        // Design question: Does --workspace flag compare workspaces or checks the conditions against the specified workspace?
        // Alternative name: --act-on-window-id.
        // Alternative 2: `with-context [--window-id <window-id>] [--workspace <workspace>] <subcommand>` command
        // Alternative 3: `env [name=value]... <subcommand>` command
        // Alternative 4: --window-id and --workspace flags for marspace top-level command + marspace subcommand
        arguments: [
            .position(\.lhs, .value(.variable, .formatVar("<lhs>"))),
            .position(\.infixOperator, .value(.operation, .word(InfixOperator.self))),
            .position(\.rhs, .value(.text, .literal("<rhs>"))),
        ],
    )
    public typealias ExitCodeType = ConditionalExitCode

    public var lhs: Lateinit<FormatVar> = .uninitialized
    public var infixOperator: Lateinit<InfixOperator> = .uninitialized
    public var rhs: Lateinit<String> = .uninitialized
}

extension ArgValue<FormatVar> {
    static func formatVar(_ placeholder: String) -> Self {
        .oneWord(placeholder) { word in
            word.interpolationTokens(interpolationChar: "%", ofInterVarType: FormatVar.self).flatMap { tokens in
                switch tokens.sequencePattern {
                    case .one(.interVar(let formatVar)): .success(formatVar)
                    default: .failure("Left hand side must be a single interpolation variable")
                }
            }
        }
    }
}

extension ArgValue<String> {
    static func literal(_ placeholder: String) -> Self {
        .oneWord(placeholder) { word in
            word.rawInterpolationTokens(interpolationChar: "%").flatMap { tokens in
                switch tokens.sequencePattern {
                    case .one(.literal(let literal)): .success(literal)
                    default: .failure("Right hand side doesn't allow interpolation variables")
                }
            }
        }
    }
}

public enum InfixOperator: String, CaseIterable, Equatable, Sendable {
    case equals = "="
    case matchesRegex = "~="
}

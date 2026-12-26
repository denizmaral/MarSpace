public struct TestNotCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .testNot,
        help: test_not_help_generated,
        arguments: [
            .position(\.testArgs.lhs, .value(.variable, .formatVar("<lhs>"))),
            .position(\.testArgs.infixOperator, .value(.operation, .word(InfixOperator.self))),
            .position(\.testArgs.rhs, .value(.text, .literal("<rhs>"))),
        ],
    )
    public typealias ExitCodeType = ConditionalExitCode

    public var testArgs = TestCmdArgs(rawArgs: [])
}

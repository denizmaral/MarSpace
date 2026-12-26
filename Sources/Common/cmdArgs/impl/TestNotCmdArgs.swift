public struct TestNotCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .testNot,
        help: test_not_help_generated,
        arguments: TestCmdArgs.parser.arguments.map { $0.at(\.testArgs) },
        rules: TestCmdArgs.parser.rules,
    )
    public typealias ExitCodeType = ConditionalExitCode

    public var testArgs = TestCmdArgs(rawArgs: [])
}

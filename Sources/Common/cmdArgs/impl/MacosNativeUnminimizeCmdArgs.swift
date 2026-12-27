public struct MacosNativeUnminimizeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .macosNativeUnminimize,
        help: macos_native_unminimize_help_generated,
        arguments: [],
    )
}

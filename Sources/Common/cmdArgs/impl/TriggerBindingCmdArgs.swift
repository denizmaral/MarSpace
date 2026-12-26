public struct TriggerBindingCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .triggerBinding,
        help: trigger_binding_help_generated,
        arguments: [
            .position(\.binding, .value(.binding, .text("<binding>"), dashes: .optional)),
            .option(.mode, \._mode, .text("<mode-id>"), isRequired: true),
        ],
    )
    public typealias ExitCodeType = Int32ExitCode

    public var _mode: String? = nil
    public var binding: Lateinit<String> = .uninitialized
}

extension TriggerBindingCmdArgs {
    public var mode: String { _mode.orDie() }
}

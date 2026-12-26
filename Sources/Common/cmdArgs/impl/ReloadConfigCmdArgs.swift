public struct ReloadConfigCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .reloadConfig,
        help: reload_config_help_generated,
        arguments: [
            .flag(.noGui, \.noGui),
            .flag(.dryRun, \.dryRun),
            .flag(.warningsAsErrors, \.warningsAsErrors),
        ],
    )

    public var noGui: Bool = false
    public var dryRun: Bool = false
    public var warningsAsErrors: Bool = false
}

public struct FullscreenCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    public init(rawArgs: [String], toggle: ToggleEnum) {
        self.commonState = .init(rawArgs.slice)
        self.toggle = toggle
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .fullscreen,
        help: fullscreen_help_generated,
        arguments: [
            .optionalPosition(\.toggle, .value(.state, .onOrOff)),
            .windowId,
            .flag(.noOuterGaps, \.noOuterGaps),
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .excludes(.noOuterGaps, .state, in: [ToggleEnum.off]),
            .needs(.failIfNoop, .state),
        ],
    )

    public var toggle: ToggleEnum = .toggle
    public var noOuterGaps: Bool = false
    public var failIfNoop: Bool = false
}

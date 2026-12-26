public struct PopOutCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    public init(rawArgs: [String], toggle: ToggleEnum) {
        self.commonState = .init(rawArgs.slice)
        self.toggle = toggle
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .popOut,
        help: pop_out_help_generated,
        arguments: [
            .optionalPosition(\.toggle, .value(.state, .onOrOff)),
            .windowId,
        ],
    )

    public var toggle: ToggleEnum = .toggle
}

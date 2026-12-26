public struct ListModesCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) {
        self.commonState = .init(rawArgs)
    }
    public static let parser: CmdParser<Self> = .init(
        kind: .listModes,
        help: list_modes_help_generated,
        arguments: [
            .flag(.current, \.current),
            .flag(.count, \.outputOnlyCount),
            .flag(.json, \.json),
        ],
        rules: [
            .atMostOne([.count, .current]),
            .atMostOne([.count, .json]),
        ],
    )

    public var current: Bool = false
    public var json: Bool = false
    public var outputOnlyCount: Bool = false
}

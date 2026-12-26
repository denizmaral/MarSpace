public struct ListAppsCmdArgs: ListCmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let objects = AeroObjKind.app
    public static let defaultFormat: [InterToken<InterVar>] = [
        .interVar(.formatVar(.app(.appPid))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
        .interVar(.formatVar(.app(.appBundleId))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
        .interVar(.formatVar(.app(.appName))),
    ]
    public static let parser: CmdParser<Self> = .init(
        kind: .listApps,
        help: list_apps_help_generated,
        arguments: [
            .flagOrNo(.macosNativeHidden, \.macosHidden),
        ] + Argument.output,
        rules: .ofTheOutput,
    )

    public var macosHidden: Bool?
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false
}

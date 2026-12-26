public struct MacosNativeFullscreenCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .macosNativeFullscreen,
        help: macos_native_fullscreen_help_generated,
        arguments: [
            .optionalPosition(\.toggle, .value(.state, .onOrOff)),
            .windowId,
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .needs(.failIfNoop, .state),
        ],
    )

    public var toggle: ToggleEnum = .toggle
    public var failIfNoop: Bool = false
}

public enum ToggleEnum: String, CaseIterable, Sendable {
    case on, off, toggle
}

extension ArgValue<ToggleEnum> {
    /// Without a word it's `toggle`
    static var onOrOff: Self { .word(ToggleEnum.self, [.on, .off]) }
}

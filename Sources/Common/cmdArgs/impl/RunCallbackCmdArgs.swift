public struct RunCallbackCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .runCallback,
        help: run_callback_help_generated,
        arguments: [
            .position(\.callback, .value(.callback, .word(CallbackKind.self))),
            .windowId,
            .flag(.forEveryWindow, \.forEveryWindow),
        ],
        rules: [
            .atMostOne([.forEveryWindow, .windowId]),
            .needs(.forEveryWindow, .callback, in: [CallbackKind.onWindowDetected]),
            .needs(.windowId, .callback, in: [CallbackKind.onWindowDetected]),
        ],
    )

    /*conforms*/ public typealias ExitCodeType = Int32ExitCode
    public var forEveryWindow: Bool = false
    public var callback: Lateinit<CallbackKind> = .uninitialized

    public enum CallbackKind: String, CaseIterable, Equatable, Sendable {
        case onWindowDetected = "on-window-detected"
        case onFocusChanged = "on-focus-changed"
        case onFocusedMonitorChanged = "on-focused-monitor-changed"
    }
}

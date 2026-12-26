public struct MoveMouseCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    public init(rawArgs: [String], mouseTarget: MouseTarget) {
        self.commonState = .init(rawArgs.slice)
        self.mouseTarget = .initialized(mouseTarget)
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .moveMouse,
        help: move_mouse_help_generated,
        arguments: [
            .position(\.mouseTarget, .value(.mouseTarget, .word(MouseTarget.self))),
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .needs(.failIfNoop, .mouseTarget, in: [MouseTarget.windowLazyCenter, .monitorLazyCenter]),
        ],
    )

    public var failIfNoop: Bool = false
    public var mouseTarget: Lateinit<MouseTarget> = .uninitialized
}

public enum MouseTarget: String, CaseIterable, Sendable, Codable {
    case monitorLazyCenter = "monitor-lazy-center"
    case monitorForceCenter = "monitor-force-center"

    case windowLazyCenter = "window-lazy-center"
    case windowForceCenter = "window-force-center"
}

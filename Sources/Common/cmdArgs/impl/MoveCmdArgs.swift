public struct MoveCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    public init(rawArgs: [String], direction: CardinalDirection) {
        self.commonState = .init(rawArgs.slice)
        self.direction = .initialized(direction)
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .move,
        help: move_help_generated,
        arguments: [
            .position(\.direction, .value(.direction, .word(CardinalDirection.self))),
            .windowId,
            .option(.boundaries, \.rawBoundaries, .word(Boundaries.self)),
            .option(.boundariesAction, \.rawBoundariesAction, .word(WhenBoundariesCrossed.self)),
            .flag(.failIfFullscreen, \.failIfFullscreen),
            .flag(.failIfMacosNativeFullscreen, \.failIfMacosNativeFullscreen),
        ],
    )

    public var direction: Lateinit<CardinalDirection> = .uninitialized
    public var rawBoundaries: Boundaries? = nil
    public var rawBoundariesAction: WhenBoundariesCrossed? = nil
    public var failIfFullscreen: Bool = false
    public var failIfMacosNativeFullscreen: Bool = false

    public enum Boundaries: String, CaseIterable, Equatable, Sendable {
        case workspace
        case allMonitorsOuterFrame = "all-monitors-outer-frame"
    }

    public enum WhenBoundariesCrossed: String, CaseIterable, Equatable, Sendable {
        case stop = "stop"
        case fail = "fail"
        case createImplicitContainer = "create-implicit-container"
    }
}

extension MoveCmdArgs {
    public var boundaries: Boundaries { rawBoundaries ?? .workspace }
    public var boundariesAction: WhenBoundariesCrossed { rawBoundariesAction ?? .createImplicitContainer }
}

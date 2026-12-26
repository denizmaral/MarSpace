public struct FocusCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    /// What a window that is named, or counted, doesn't go with
    private static let ofNoSingleWindow: [ArgName] = [
        .direction, .dfsStep, .ignoreFloating, .boundaries, .boundariesAction, .failIfFullscreen, .failIfMacosNativeFullscreen, .wrapAround,
    ]

    public static let parser: CmdParser<Self> = .init(
        kind: .focus,
        help: focus_help_generated,
        arguments: [
            .optionalPosition(
                \.cardinalOrDfsDirection,
                .value(.direction, .word(CardinalDirection.self)) { .direction($0) },
                .value(.dfsStep, .word(DfsNextPrev.self)) { .dfsNextPrev($0) },
            ),
            .windowId,
            .option(.dfsIndex, \.dfsIndex, .integer("<dfs-index>")),
            .flag(.ignoreFloating, \.floatingAsTiling, sets: false),
            .option(.boundaries, \.rawBoundaries, .word(Boundaries.self)),
            .option(.boundariesAction, \.rawBoundariesAction, .word(WhenBoundariesCrossed.self)),
            .flag(.failIfFullscreen, \.failIfFullscreen),
            .flag(.failIfMacosNativeFullscreen, \.failIfMacosNativeFullscreen),
            .flag(.wrapAround, \.wrapAroundAlias),
        ],
        rules: [
            .atLeastOne([.direction, .dfsStep, .windowId, .dfsIndex]),
            .excludes(.windowId, ofNoSingleWindow + [.dfsIndex]),
            .excludes(.dfsIndex, ofNoSingleWindow),
            .atMostOne([.wrapAround, .boundariesAction]),
            .atMostOne([.wrapAround, .boundaries]),
            .needs(.init(.boundariesAction, [WhenBoundariesCrossed.wrapAroundAllMonitors]), .init(.boundaries, [Boundaries.allMonitorsOuterFrame])),
            .needs(.failIfFullscreen, .direction),
            .needs(.failIfMacosNativeFullscreen, .direction),
            .excludes(.dfsStep, .boundaries, in: [Boundaries.allMonitorsOuterFrame]),
        ],
    )

    public var rawBoundaries: Boundaries? = nil // todo cover boundaries wrapping with tests
    public var rawBoundariesAction: WhenBoundariesCrossed? = nil
    public var failIfFullscreen: Bool = false
    public var failIfMacosNativeFullscreen: Bool = false
    fileprivate var wrapAroundAlias: Bool = false
    public var dfsIndex: UInt32? = nil
    public var cardinalOrDfsDirection: CardinalOrDfsDirection? = nil
    public var floatingAsTiling: Bool = true

    public init(rawArgs: StrArrSlice, cardinalOrDfsDirection: CardinalOrDfsDirection) {
        self.commonState = .init(rawArgs)
        self.cardinalOrDfsDirection = cardinalOrDfsDirection
    }

    public init(rawArgs: StrArrSlice, windowId: OpaqueWindowId) {
        self.commonState = .init(rawArgs)
        self.windowId = windowId
    }

    public enum Boundaries: String, CaseIterable, Equatable, Sendable {
        case workspace
        case allMonitorsOuterFrame = "all-monitors-outer-frame"
    }
    public enum WhenBoundariesCrossed: String, CaseIterable, Equatable, Sendable {
        case stop = "stop"
        case fail = "fail"
        case wrapAroundTheWorkspace = "wrap-around-the-workspace"
        case wrapAroundAllMonitors = "wrap-around-all-monitors"
    }
}

public enum FocusCmdTarget {
    case direction(CardinalDirection)
    case windowId(OpaqueWindowId)
    case dfsIndex(UInt32)
    case dfsRelative(DfsNextPrev)
}

extension FocusCmdArgs {
    public var target: FocusCmdTarget {
        if let cardinalOrDfsDirection {
            return switch cardinalOrDfsDirection {
                case .direction(let dir): .direction(dir)
                case .dfsNextPrev(let nextPrev): .dfsRelative(nextPrev)
            }
        }
        if let windowId {
            return .windowId(windowId)
        }
        if let dfsIndex {
            return .dfsIndex(dfsIndex)
        }
        die("Parser invariants are broken")
    }

    public var boundaries: Boundaries { rawBoundaries ?? .workspace }
    public var boundariesAction: WhenBoundariesCrossed {
        wrapAroundAlias ? .wrapAroundTheWorkspace : (rawBoundariesAction ?? .stop)
    }
}

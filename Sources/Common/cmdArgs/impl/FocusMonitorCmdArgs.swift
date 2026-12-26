public struct FocusMonitorCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .focusMonitor,
        help: focus_monitor_help_generated,
        arguments: [
            .position(\.target, .direction, .step, .patterns),
            .flag(.wrapAround, \.wrapAround),
        ],
        rules: [
            .patternsDontWrapAround,
        ],
    )

    public init(rawArgs: StrArrSlice, target: MonitorTarget) {
        self.commonState = .init(rawArgs)
        self.target = .initialized(target)
    }

    public var wrapAround: Bool = false
    public var target: Lateinit<MonitorTarget> = .uninitialized
}

public enum MonitorTarget: Equatable, Sendable {
    case direction(CardinalDirection)
    case relative(NextPrev)
    case patterns([MonitorDescription])

    public var directionOrNil: CardinalDirection? {
        switch self {
            case .direction(let direction): direction
            default: nil
        }
    }
}

extension ArgRule {
    static let patternsDontWrapAround: Self = .atMostOne([.wrapAround, .monitorPatterns])
}

extension PositionValue<MonitorTarget> {
    static var direction: Self { .value(.direction, .word(CardinalDirection.self)) { .direction($0) } }
    static var step: Self { .value(.step, .word(NextPrev.self)) { .relative($0) } }
    static var patterns: Self { .value(.monitorPatterns, .list(of: .oneWord("<monitor-pattern>", parseMonitorDescription)), dashes: .optional) { .patterns($0) } }
}

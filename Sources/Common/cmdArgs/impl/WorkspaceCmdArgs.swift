public struct WorkspaceCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .workspace,
        help: workspace_help_generated,
        arguments: [
            .position(\.target, .step, .name),
            .flag(.autoBackAndForth, \._autoBackAndForth),
            .flag(.wrapAround, \._wrapAround),
            .flag(.failIfNoop, \.failIfNoop),
            .stdin,
            .noStdin,
        ],
        rules: [
            .needs(.wrapAround, .step),
            .atMostOne([.step, .autoBackAndForth, .failIfNoop]),
            .needs(.stdin, .step),
            .needs(.noStdin, .step),
            .atMostOne([.stdin, .noStdin]),
        ],
    )

    public var target: Lateinit<WorkspaceTarget> = .uninitialized
    public var _autoBackAndForth: Bool?
    public var failIfNoop: Bool = false
    public var _wrapAround: Bool?
}

extension WorkspaceCmdArgs {
    public var wrapAround: Bool { _wrapAround ?? false }
    public var autoBackAndForth: Bool { _autoBackAndForth ?? false }
    public var useStdin: Bool { commonState.explicitStdinFlag ?? false }
}

public enum WorkspaceTarget: Equatable, Sendable {
    case relative(NextPrev)
    case direct(WorkspaceName)

    public var isRelatve: Bool {
        switch self {
            case .relative: true
            default: false
        }
    }
}

extension PositionValue<WorkspaceTarget> {
    static var step: Self { .value(.step, .word(NextPrev.self)) { .relative($0) } }
    static var name: Self { .value(.workspaceName, .workspaceName, dashes: .optional) { .direct($0) } }
}

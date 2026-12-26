public struct VolumeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .volume,
        help: volume_help_generated,
        arguments: [
            .position(
                \.action,
                .value(.change, .word(VolumeAction.Change.self)) { $0.action },
                .value(.level, .word("set", followedBy: .integer("<number>", 0 ... 100))) { .set($0) },
            ),
            .flag(.noGui, \.gui, sets: false),
        ],
    )

    public var gui: Bool = true
    public var action: Lateinit<VolumeAction> = .uninitialized
}

public enum VolumeAction: Equatable, Sendable {
    case up, down, muteToggle, muteOn, muteOff
    case set(Int)

    /// What needs no number, as the command line has it
    fileprivate enum Change: String, CaseIterable {
        case up, down
        case muteToggle = "mute-toggle"
        case muteOn = "mute-on"
        case muteOff = "mute-off"

        var action: VolumeAction {
            switch self {
                case .up: .up
                case .down: .down
                case .muteToggle: .muteToggle
                case .muteOn: .muteOn
                case .muteOff: .muteOff
            }
        }
    }
}

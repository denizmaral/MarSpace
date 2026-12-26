public struct LayoutCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .layout,
        help: layout_help_generated,
        arguments: [
            .position(\.toggleBetween, .value(.layouts, .list(of: .word(LayoutDescription.self, otherSpellings: ["list": .tiles, "h_list": .h_tiles, "v_list": .v_tiles])))),
            .windowId,
            .workspace,
            .flag(.root, \.root),
            .flag(.failIfNoop, \.failIfNoop),
            .flag(.forNextDetectedWindow, \.forNextDetectedWindow),
        ],
        rules: [
            .atMostOne([.windowId, .workspace]),
            .excludes(.forNextDetectedWindow, [.windowId, .workspace, .root, .failIfNoop]),
            .needs(.forNextDetectedWindow, .layouts, in: LayoutDescription.ofOneWindow),
            .single(.forNextDetectedWindow, .layouts),
            .excludes(.root, .layouts, in: LayoutDescription.ofOneWindow),
            .needs(.workspace, .root),
            .single(.failIfNoop, .layouts),
        ],
    )

    public var toggleBetween: Lateinit<[LayoutDescription]> = .uninitialized

    public init(rawArgs: [String], toggleBetween: [LayoutDescription]) {
        self.commonState = .init(rawArgs.slice)
        self.toggleBetween = .initialized(toggleBetween)
    }

    public enum LayoutDescription: String, CaseIterable, Equatable, Sendable, AeroAny {
        case accordion, tiles
        case horizontal, vertical
        case h_accordion, v_accordion, h_tiles, v_tiles
        case tiling, floating

        /// Not of a container
        static let ofOneWindow: [Self] = [.tiling, .floating]
    }

    public var root: Bool = false
    public var failIfNoop: Bool = false
    public var forNextDetectedWindow: Bool = false
}

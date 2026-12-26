public struct ListWindowsCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let parser: CmdParser<Self> = .init(
        kind: .listWindows,
        help: list_windows_help_generated,
        arguments: [
            .flag(.all, \.allAlias),
            .flag(.focused, \.filteringFlags.focused),
            .option(.monitor, \.filteringFlags.monitors, .list(of: .monitorId)),
            .option(.workspace, \.filteringFlags.workspaces, .list(of: .workspaceFilter)),
            .option(.pid, \.filteringFlags.pidFilter, .integer("<pid>")),
            .option(.appBundleId, \.filteringFlags.appIdFilter, .text("<app-bundle-id>"), otherSpelling: "--app-id"),
            .format(\._format, for: .window),
            .flag(.count, \.outputOnlyCount),
            .flag(.json, \.json),
        ],
        rules: [
            .atLeastOne([.all, .focused, .monitor, .workspace]),
            .excludes(.all, [.focused, .monitor, .workspace, .pid, .appBundleId]),
            .excludes(.focused, [.monitor, .workspace, .pid, .appBundleId]),
            .atMostOne([.count, .format]),
            .atMostOne([.count, .json]),
        ],
    )

    fileprivate var allAlias: Bool = false

    public var filteringFlags = FilteringFlags()
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false

    public struct FilteringFlags: Withable, Equatable, Sendable {
        public var monitors: [MonitorId] = []
        public var focused: Bool = false
        public var workspaces: [WorkspaceFilter] = []
        public var pidFilter: Int32?
        public var appIdFilter: String?
    }
}

extension ListWindowsCmdArgs {
    public var format: [InterToken<InterVar>] {
        _format.isEmpty
            ? [
                .interVar(.formatVar(.window(.windowId))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
                .interVar(.formatVar(.app(.appName))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
                .interVar(.formatVar(.window(.windowTitle))),
            ]
            : _format
    }
}

func parseListWindowsCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ListWindowsCmdArgs> {
    parseSpecificCmdArgs(ListWindowsCmdArgs(commonState: .init(args)), args)
        .map { raw in
            raw.allAlias ? raw.with(\.filteringFlags.monitors, [.all]).with(\.allAlias, false) : raw // Normalize alias
        }
        .flatMap { if $0.json, let msg = getErrorIfFormatIsIncompatibleWithJson($0._format) { .failure([msg]) } else { .cmd($0) } }
}

public enum WorkspaceFilter: Equatable, Sendable {
    case focused
    case visible
    case name(WorkspaceName)
}

extension ArgValue<WorkspaceFilter> {
    fileprivate static var workspaceFilter: Self {
        .init(forms: ["<workspace-name>", "focused", "visible"]) { words in
            switch words[0] {
                case "focused": .succ(.focused, advanceBy: 1)
                case "visible": .succ(.visible, advanceBy: 1)
                default: ArgValue<WorkspaceName>.workspaceName.map { .name($0) }.read(words)
            }
        }
    }
}

public enum FormatVar: RawRepresentable, Equatable, CaseIterable, Sendable {
    case window(WindowFormatVar)
    case workspace(WorkspaceFormatVar)
    case app(AppFormatVar)
    case monitor(MonitorFormatVar)

    // periphery:ignore
    private var kind: AeroObjKind {
        switch self {
            case .app: .app
            case .monitor: .monitor
            case .window: .window
            case .workspace: .workspace
        }
    }

    public static var allCases: [FormatVar] {
        AeroObjKind.allCases.flatMap {
            switch $0 {
                case .app: AppFormatVar.allCases.map(FormatVar.app)
                case .monitor: MonitorFormatVar.allCases.map(FormatVar.monitor)
                case .window: WindowFormatVar.allCases.map(FormatVar.window)
                case .workspace: WorkspaceFormatVar.allCases.map(FormatVar.workspace)
            }
        }
    }

    public init?(rawValue: String) {
        let value = AeroObjKind.allCases.map { kind in
            switch kind {
                case .app: AppFormatVar(rawValue: rawValue).map(FormatVar.app)
                case .monitor: MonitorFormatVar(rawValue: rawValue).map(FormatVar.monitor)
                case .window: WindowFormatVar(rawValue: rawValue).map(FormatVar.window)
                case .workspace: WorkspaceFormatVar(rawValue: rawValue).map(FormatVar.workspace)
            }
        }.filterNotNil()
        switch value.sequencePattern {
            case .empty: return nil
            case .one(let it): self = it
            default: die("FormatVar clash: \(value)")
        }
    }

    public var rawValue: String {
        switch self {
            case .app(let it): it.rawValue
            case .monitor(let it): it.rawValue
            case .window(let it): it.rawValue
            case .workspace(let it): it.rawValue
        }
    }

    public enum WindowFormatVar: String, Equatable, CaseIterable, Sendable {
        case windowId = "window-id"
        case windowIdNative = "window-id-native"
        case windowIsFullscreen = "window-is-fullscreen"
        case windowTitle = "window-title"
        case windowLayout = "window-layout" // An alias for windowParentContainerLayout
        case windowParentContainerLayout = "window-parent-container-layout"
    }

    public enum WorkspaceFormatVar: String, Equatable, CaseIterable, Sendable {
        case workspaceName = "workspace"
        case workspaceFocused = "workspace-is-focused"
        case workspaceVisible = "workspace-is-visible"
        case workspaceRootContainerLayout = "workspace-root-container-layout"
        case workspaceLayout = "workspace-layout"
    }

    public enum AppFormatVar: String, Equatable, CaseIterable, Sendable {
        case appBundleId = "app-bundle-id"
        case appName = "app-name"
        case appPid = "app-pid"
        case appExecPath = "app-exec-path"
        case appBundlePath = "app-bundle-path"
    }

    public enum MonitorFormatVar: String, Equatable, CaseIterable, Sendable {
        case monitorId_oneBased = "monitor-id"
        case monitorAppKitNsScreenScreensId = "monitor-appkit-nsscreen-screens-id"
        case monitorName = "monitor-name"
        case monitorIsMain = "monitor-is-main"
    }
}

public enum PlainInterVar: String, CaseIterable, Sendable, Equatable {
    case rightPadding = "right-padding"
    case newline = "newline"
    case tab = "tab"
}

public enum InterVar: RawRepresentable, Equatable, CaseIterable, Sendable {
    case formatVar(FormatVar)
    case plainInterVar(PlainInterVar)

    private enum Kind: CaseIterable, Equatable, Sendable {
        case formatVar
        case plainInterVar
    }

    // periphery:ignore
    private var kind: Kind {
        switch self {
            case .formatVar: .formatVar
            case .plainInterVar: .plainInterVar
        }
    }

    public static var allCases: [InterVar] {
        Kind.allCases.flatMap { kind in
            switch kind {
                case .formatVar: FormatVar.allCases.map(InterVar.formatVar)
                case .plainInterVar: PlainInterVar.allCases.map(InterVar.plainInterVar)
            }
        }
    }

    public init?(rawValue: String) {
        let this: [Self] = Kind.allCases.map { kind in
            switch kind {
                case .formatVar: FormatVar(rawValue: rawValue).map(InterVar.formatVar)
                case .plainInterVar: PlainInterVar(rawValue: rawValue).map(InterVar.plainInterVar)
            }
        }.filterNotNil()
        switch this.sequencePattern {
            case .empty: return nil
            case .one(let it): self = it
            default: die("Clashed cases: \(this)")
        }
    }

    public var rawValue: String {
        switch self {
            case .formatVar(let it): it.rawValue
            case .plainInterVar(let it): it.rawValue
        }
    }
}

public enum AeroObjKind: CaseIterable, Sendable {
    case window, workspace, app, monitor
}

public func getAvailableInterVars(for kind: AeroObjKind) -> [String] {
    _getAvailableInterVars(for: kind) + PlainInterVar.allCases.map(\.rawValue)
}

private func _getAvailableInterVars(for kind: AeroObjKind) -> [String] {
    switch kind {
        case .app: FormatVar.AppFormatVar.allCases.map(\.rawValue)
        case .monitor: FormatVar.MonitorFormatVar.allCases.map(\.rawValue)
        case .workspace:
            FormatVar.WorkspaceFormatVar.allCases.map(\.rawValue) +
                _getAvailableInterVars(for: .monitor)
        case .window:
            FormatVar.WindowFormatVar.allCases.map(\.rawValue) +
                _getAvailableInterVars(for: .workspace) +
                _getAvailableInterVars(for: .app)
    }
}

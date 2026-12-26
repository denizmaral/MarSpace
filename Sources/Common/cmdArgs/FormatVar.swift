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

public enum ValueType: String, Sendable {
    case bool = "Bool"
    case int = "Int"
    case string = "String"
}

extension FormatVar {
    public var type: ValueType {
        switch self {
            case .window(.windowId), .window(.windowIdNative), .app(.appPid), .monitor(.monitorId_oneBased), .monitor(.monitorAppKitNsScreenScreensId): .int
            case .window(.windowIsFullscreen), .workspace(.workspaceFocused), .workspace(.workspaceVisible), .monitor(.monitorIsMain): .bool
            case .window(.windowTitle), .window(.windowLayout), .window(.windowParentContainerLayout), .workspace(.workspaceName),
                 .workspace(.workspaceRootContainerLayout), .workspace(.workspaceLayout), .app(.appBundleId), .app(.appName), .app(.appExecPath), .app(.appBundlePath),
                 .monitor(.monitorName): .string
        }
    }

    /// Whether an object can be without it
    public func canBeMissing(in object: AeroObjKind) -> Bool {
        switch self {
            case .window(.windowId), .window(.windowTitle), .window(.windowIsFullscreen), .app(.appPid): false
            // A popup has no place in the layout
            case .window(.windowIdNative), .window(.windowLayout), .window(.windowParentContainerLayout): true
            case .app(.appBundleId), .app(.appName), .app(.appExecPath), .app(.appBundlePath): true
            case .monitor(.monitorId_oneBased): true
            // A window can be on no workspace, and so on no monitor
            case .workspace, .monitor(.monitorAppKitNsScreenScreensId), .monitor(.monitorName), .monitor(.monitorIsMain): object == .window
        }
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
    formatVars(of: kind).map(\.rawValue) + PlainInterVar.allCases.map(\.rawValue)
}

/// Those that a format of such an object can have: its own and those of what it belongs to
public func formatVars(of kind: AeroObjKind) -> [FormatVar] {
    switch kind {
        case .app: FormatVar.AppFormatVar.allCases.map(FormatVar.app)
        case .monitor: FormatVar.MonitorFormatVar.allCases.map(FormatVar.monitor)
        case .workspace: FormatVar.WorkspaceFormatVar.allCases.map(FormatVar.workspace) + formatVars(of: .monitor)
        case .window: FormatVar.WindowFormatVar.allCases.map(FormatVar.window) + formatVars(of: .workspace) + formatVars(of: .app)
    }
}

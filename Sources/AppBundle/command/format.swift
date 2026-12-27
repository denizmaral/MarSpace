import Common
import Foundation

struct WindowWithPrefetchedTitle {
    let window: Window
    let title: String?

    private init(window: Window, title: String?) {
        self.window = window
        self.title = title
    }

    @MainActor
    static func resolveWindow(_ window: Window, for formatVar: FormatVar, _ cm: CancellationMode) async throws -> Self {
        try await resolveWindow(window, needsTitle: formatVar == .window(.windowTitle), cm)
    }

    @MainActor
    static func resolveWindow(_ window: Window, for format: [InterToken<InterVar>], _ cm: CancellationMode) async throws -> Self {
        try await resolveWindow(window, needsTitle: needsTitle(format), cm)
    }

    /// The apps are asked at the same time. The title is empty if the app doesn't answer in time
    @MainActor
    static func resolveWindows(_ windows: [Window], for format: [InterToken<InterVar>]) async throws -> [Self] {
        if !needsTitle(format) { return windows.map { .init(window: $0, title: nil) } }
        let titles = try await Array(windows.grouped(by: \.app.pid).values).mapConcurrently { windows in
            try await windows.first?.app.titles(of: windows.map(\.windowId)) ?? [:]
        }
        let titleOf = titles.reduce(into: [:]) { $0.merge($1) { title, _ in title } }
        return windows.map { .init(window: $0, title: titleOf[$0.windowId] ?? "") }
    }

    private static func needsTitle(_ format: [InterToken<InterVar>]) -> Bool {
        format.contains { $0 == .interVar(.formatVar(.window(.windowTitle))) }
    }

    @MainActor
    private static func resolveWindow(_ window: Window, needsTitle: Bool, _ cm: CancellationMode) async throws -> Self {
        let title = needsTitle ? try await window.getTitle(cm) : nil
        return .init(window: window, title: title)
    }

    static func forTest(window: Window, title: String?) -> Self {
        .init(window: window, title: title)
    }
}

enum AeroObj {
    case window(WindowWithPrefetchedTitle)
    case workspace(Workspace)
    case app(any AbstractApp)
    case monitor(MonitorInfo)

    var kind: AeroObjKind {
        switch self {
            case .window: .window
            case .workspace: .workspace
            case .app: .app
            case .monitor: .monitor
        }
    }
}

extension String {
    /// With a space for each end of a line, also those that only some readers take for one (U+2028, and U+001C to U+001E: `splitlines` of Python)
    fileprivate var onOneLine: String {
        String(map { $0.isNewline || ("\u{1C}" ... "\u{1E}").contains($0) ? " " : $0 })
    }
}

extension [AeroObj] {
    /// A line for each, unless the format has `%{newline}`: the title of a window is whatever its app says, and a web page gives its own to the browser. A line
    /// break in it would look like another window to a script. `formatToJson` has the values as they are
    @MainActor
    func format(_ format: [InterToken<InterVar>]) -> Result<[String], [InterVarExpansionError]> {
        var cellTable: [[Cell<String>]] = []
        for obj in self {
            var line: [Cell<String>] = []
            var curCell: String = ""
            var errors = [InterVarExpansionError]()
            for token in format {
                switch token {
                    case .interVar(.plainInterVar(.rightPadding)):
                        line.append(Cell(value: curCell, rightPadding: true))
                        curCell = ""
                    case .literal(let literal):
                        curCell += literal
                    case .interVar(let interVar):
                        switch interVar.expandFormatVar(obj: obj) {
                            case .success(let expanded):
                                switch interVar {
                                    case .formatVar: curCell += expanded.toString().onOneLine
                                    case .plainInterVar: curCell += expanded.toString() // The format asks for it
                                }
                            case .failure(let error): errors.append(error)
                        }
                }
            }
            if !errors.isEmpty { return .failure(errors) }
            line.append(Cell(value: curCell, rightPadding: false))
            cellTable.append(line)
        }
        let result = cellTable
            .transposed()
            .map { column in
                let columndWidth = column.lazy.map { $0.value.count }.max().orDie()
                return column.map {
                    $0.rightPadding
                        ? $0.value + String(repeating: " ", count: columndWidth - $0.value.count)
                        : $0.value
                }
            }
            .transposed()
            .map { line in line.joined(separator: "") }
        return .success(result)
    }
}

enum Primitive: Encodable {
    case bool(Bool)
    case int(Int64)
    case string(String)
    /// The object has no such value. The text says so, where a value is expected: on the command line. For agents it's null (`CmdArgsCommonState.missingValuesAreNull`)
    case missing(String)

    var kind: ValueType {
        switch self {
            case .bool: .bool
            case .int: .int
            case .string, .missing: .string
        }
    }

    var isMissing: Bool { if case .missing = self { true } else { false } }

    func toString() -> String {
        switch self {
            case .bool(let x): x.description
            case .int(let x): x.description
            case .string(let x), .missing(let x): x
        }
    }

    func encode(to encoder: any Encoder) throws {
        let value: Encodable = switch self {
            case .bool(let x): x
            case .int(let x): x
            case .string(let x), .missing(let x): x
        }
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public static func int(_ int: UInt32) -> Self { .int(Int64(exactly: int).orDie()) }
    public static func int(_ int: UInt64) -> Self { .int(Int64(exactly: int).orDie()) }
    public static func int(_ int: Int32) -> Self { .int(Int64(exactly: int).orDie()) }
    public static func int(_ int: Int) -> Self { .int(Int64(exactly: int).orDie()) }
}

private struct Cell<T> {
    let value: T
    let rightPadding: Bool
}

extension FormatVar {
    @MainActor func expandFormatVar(obj: AeroObj) -> Result<Primitive, InterVarExpansionError> {
        switch (obj, self) {
            case (.window(let w), .workspace):
                return w.window.nodeWorkspace.flatMap(AeroObj.workspace).map(expandFormatVar) ?? .success(.missing("NULL-WORKSPACE"))
            case (.window(let w), .monitor):
                return w.window.nodeMonitorInfo.flatMap(AeroObj.monitor).map(expandFormatVar) ?? .success(.missing("NULL-MONITOR"))
            case (.window(let w), .app):
                return expandFormatVar(obj: .app(w.window.app))
            case (.window(_), .window): break

            case (.workspace(let ws), .monitor):
                return expandFormatVar(obj: AeroObj.monitor(ws.workspaceMonitorInfo))
            case (.workspace, _): break

            case (.app(_), _): break
            case (.monitor(_), _): break
        }

        switch (obj, self) {
            case (.window(let w), .window(let f)):
                return switch f {
                    case .windowId: .success(.int(w.window.windowId.rawId))
                    case .windowIdNative: .success((w.window.app as? MacApp)?.nativeWindowId(of: w.window.windowId).map(Primitive.int) ?? .missing("NULL-WINDOW-ID"))
                    case .windowIsFullscreen: .success(.bool(w.window.isFullscreen))
                    case .windowTitle: .success(.string(w.title.orDie("Title wasn't prefetched")))
                    case .windowLayout, .windowParentContainerLayout: toLayoutResult(w: w.window)
                }
            case (.workspace(let w), .workspace(let f)):
                return switch f {
                    case .workspaceName: .success(.string(w.name))
                    case .workspaceVisible: .success(.bool(w.isVisible))
                    case .workspaceFocused: .success(.bool(globalFocus.workspace == w))
                    case .workspaceRootContainerLayout: .success(.string(toLayoutString(tc: w.rootTilingContainer)))
                    case .workspaceLayout: .success(.string(w.workspaceLayout.rawValue))
                }
            case (.monitor(let m), .monitor(let f)):
                return switch f {
                    case .monitorId_oneBased: .success(m.monitorId_oneBased.map { .int($0) } ?? .missing("NULL-MONITOR-ID"))
                    case .monitorAppKitNsScreenScreensId: .success(.int(m.monitorAppKitNsScreenScreensId))
                    case .monitorName: .success(.string(m.name))
                    case .monitorIsMain: .success(.bool(m.isMain))
                }
            case (.app(let a), .app(let f)):
                return switch f {
                    case .appBundleId: .success(a.rawAppBundleId.map(Primitive.string) ?? .missing("NULL-APP-BUNDLE-ID"))
                    case .appName: .success(a.name.map(Primitive.string) ?? .missing("NULL-APP-NAME"))
                    case .appPid: .success(.int(a.pid))
                    case .appExecPath: .success(a.execPath.map(Primitive.string) ?? .missing("NULL-APP-EXEC-PATH"))
                    case .appBundlePath: .success((a.bundleUrl?.path).map(Primitive.string) ?? .missing("NULL-APP-BUNDLE-PATH"))
                }
            default: break
        }
        return .failure(.unknownInterpolationVariable(unknownInterpolationVariable(variable: rawValue, obj)))
    }
}

enum InterVarExpansionError: LocalizedError, CustomStringConvertible {
    case unknownInterpolationVariable(String)
    case nullParent(String)
    case notPossible(String)
    case windowParentIllegalRelation(String)
    case rightPaddingCannotBeExpanded(String)

    public var description: String {
        switch self {
            case .unknownInterpolationVariable(let msg): msg
            case .nullParent(let msg): msg
            case .notPossible(let msg): msg
            case .windowParentIllegalRelation(let msg): msg
            case .rightPaddingCannotBeExpanded(let msg): msg
        }
    }

    public var errorDescription: String? { description }
}

extension PlainInterVar {
    @MainActor func expandFormatVar() -> Result<Primitive, InterVarExpansionError> {
        switch self {
            case .newline: .success(.string("\n"))
            case .tab: .success(.string("\t"))
            case .rightPadding:
                .failure(.rightPaddingCannotBeExpanded("\(PlainInterVar.rightPadding.rawValue.singleQuoted) interpolation variable cannot be expanded"))
        }
    }
}

extension InterVar {
    @MainActor func expandFormatVar(obj: AeroObj) -> Result<Primitive, InterVarExpansionError> {
        switch self {
            case .formatVar(let it): it.expandFormatVar(obj: obj)
            case .plainInterVar(let it): it.expandFormatVar()
        }
    }
}

func unknownInterpolationVariable(variable: String, _ obj: AeroObj) -> String {
    "Unknown interpolation variable '\(variable)'. " +
        "Possible values:\n\(getAvailableInterVars(for: obj.kind).joined(separator: "\n").prependLines("  "))"
}

private func toLayoutString(tc: TilingContainer) -> String {
    switch (tc.layout, tc.orientation) {
        case (.tiles, .h): return LayoutCmdArgs.LayoutDescription.h_tiles.rawValue
        case (.tiles, .v): return LayoutCmdArgs.LayoutDescription.v_tiles.rawValue
        case (.accordion, .h): return LayoutCmdArgs.LayoutDescription.h_accordion.rawValue
        case (.accordion, .v): return LayoutCmdArgs.LayoutDescription.v_accordion.rawValue
        case (.scrolling, .h): return "h_scrolling"
        case (.scrolling, .v): return "v_scrolling"
    }
}

private func toLayoutResult(w: Window) -> Result<Primitive, InterVarExpansionError> {
    guard let parent = w.parent else { return .failure(.nullParent("NULL-PARENT")) }
    return switch getChildParentRelation(child: w, parent: parent) {
        case .tiling(let tc): .success(.string(toLayoutString(tc: tc)))
        case .floatingWindow: .success(.string(LayoutCmdArgs.LayoutDescription.floating.rawValue))
        case .macosNativeFullscreenWindow: .success(.string("macos_native_fullscreen"))
        case .macosNativeHiddenAppWindow: .success(.string("macos_native_window_of_hidden_app"))
        case .macosNativeMinimizedWindow: .success(.string("macos_native_minimized"))
        case .macosPopupWindow: .success(.missing("NULL-WINDOW-LAYOUT"))

        case .rootTilingContainer: .failure(.notPossible("Not possible"))
        case .shimContainerRelation: .failure(.windowParentIllegalRelation("Window cannot have a shim container relation"))
    }
}

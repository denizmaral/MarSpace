import AppKit
import Common

struct ListWindowsCommand: Command {
    let args: ListWindowsCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false
    /*conforms*/ let isReadOnly = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let focus = globalFocus
        var windows: [Window] = []

        if args.filteringFlags.focused {
            switch focus.windowOrNil {
                case let window?: windows = [window]
                case nil: return .fail(io.err(noWindowIsFocused))
            }
        } else {
            var workspaces: Set<Workspace> = args.filteringFlags.workspaces.isEmpty
                ? Workspace.all.toSet()
                : args.filteringFlags.workspaces
                    .flatMap { filter in
                        switch filter {
                            case .focused: [focus.workspace]
                            case .visible: Workspace.all.filter(\.isVisible)
                            case .name(let name): Workspace.existing(byName: name.raw).map { [$0] } ?? []
                        }
                    }
                    .toSet()
            if !args.filteringFlags.monitors.isEmpty {
                let monitors: Set<MonitorPosition> = args.filteringFlags.monitors.resolveMonitors(io)
                if monitors.isEmpty { return .fail }
                workspaces = workspaces.filter { monitors.contains($0.workspaceMonitorInfo.position) }
            }
            windows = workspaces.flatMap(\.allInhabitedLeafWindowsRecursive)
            if let pid = args.filteringFlags.pidFilter {
                windows = windows.filter { $0.app.pid == pid }
            }
            if let appId = args.filteringFlags.appIdFilter {
                windows = windows.filter { $0.app.rawAppBundleId == appId }
            }
        }

        return await args.print(count: windows.count, io) {
            guard let resolved = try? await WindowWithPrefetchedTitle.resolveWindows(windows, for: args.format) else {
                io.err(bugPrompt())
                return nil
            }
            return resolved.filter { $0.window.isBound }.sortedBy([{ $0.window.app.name ?? "" }, { $0.title ?? "" }]).map(AeroObj.window)
        }
    }
}

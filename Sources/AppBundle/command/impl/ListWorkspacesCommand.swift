import AppKit
import Common

struct ListWorkspacesCommand: Command {
    let args: ListWorkspacesCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false
    /*conforms*/ let isReadOnly = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        var result: [Workspace] = Workspace.all
        if let visible = args.filteringFlags.visible {
            result = result.filter { $0.isVisible == visible }
        }
        if !args.filteringFlags.onMonitors.isEmpty {
            let monitors: Set<MonitorPosition> = args.filteringFlags.onMonitors.resolveMonitors(io)
            if monitors.isEmpty { return .fail }
            result = result.filter { monitors.contains($0.workspaceMonitorInfo.position) }
        }
        if let empty = args.filteringFlags.empty {
            result = result.filter { $0.isEffectivelyEmpty == empty }
        }

        return await args.print(count: result.count, io) { result.map(AeroObj.workspace) }
    }
}

extension [MonitorId] {
    @MainActor func resolveMonitors(_ io: CmdIo) -> Set<MonitorPosition> {
        var requested: Set<MonitorPosition> = []
        let sortedMonitors = globalSortedMonitorInfos
        for id in self {
            let resolved = id.resolve(io, sortedMonitors: sortedMonitors)
            if resolved.isEmpty {
                return []
            }
            for monitor in resolved {
                requested.insert(monitor.position)
            }
        }
        return requested
    }
}

extension MonitorId {
    @MainActor func resolve(_ io: CmdIo, sortedMonitors: [MonitorInfo]) -> [MonitorInfo] {
        switch self {
            case .focused:
                return [globalFocus.workspace.workspaceMonitorInfo]
            case .mouse:
                return [mouseLocation.monitorApproximation]
            case .all:
                return globalUnsortedMonitorInfos
            case .index(let index):
                if let monitor = sortedMonitors.getOrNil(atIndex: index) {
                    return [monitor]
                } else {
                    io.err("Invalid monitor ID: \(index + 1)")
                    return []
                }
        }
    }
}

import AppKit
import Common

struct MoveNodeToMonitorCommand: Command {
    let args: MoveNodeToMonitorCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        guard let currentMonitor = window.nodeMonitorInfo else {
            return .fail(io.err(windowIsntPartOfTree(window)))
        }
        switch args.target.val.resolve(currentMonitor, wrapAround: args.wrapAround) {
            case .success(let targetMonitor):
                assignAppWorkspace(of: window, targetMonitor.visibleWorkspace)
                return moveWindow(
                    window, to: targetMonitor, args.target.val.directionOrNil, io, focusFollowsWindow: args.focusFollowsWindow, failIfNoop: args.failIfNoop,
                )
            case .failure(let msg):
                return .fail(io.err(msg))
        }
    }
}

/// To the workspace that the monitor shows
/// - Parameter direction: it comes in at the side that it comes from. nil: at the end
@MainActor
func moveWindow(
    _ window: Window, to monitor: MonitorInfo, _ direction: CardinalDirection?, _ io: CmdIo, focusFollowsWindow: Bool, failIfNoop: Bool,
) -> BinaryExitCode {
    let workspace = monitor.visibleWorkspace
    let isFirst = direction.map { $0.isPositive && workspace.rootTilingContainer.orientation == $0.orientation } ?? false
    return moveWindowToWorkspace(
        window, workspace, io, focusFollowsWindow: focusFollowsWindow, failIfNoop: failIfNoop, index: isFirst ? 0 : INDEX_BIND_LAST,
    )
}

func windowIsntPartOfTree(_ window: Window) -> String {
    "Window \(window.windowId) is not part of tree (minimized or hidden)"
}

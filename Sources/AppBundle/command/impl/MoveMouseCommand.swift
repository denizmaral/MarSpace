import AppKit
import Common

struct MoveMouseCommand: Command {
    let args: MoveMouseCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let mouse = mouseLocation
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        switch args.mouseTarget.val {
            case .windowLazyCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the window. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .windowForceCenter:
                guard let rect = await windowSubjectRectOrReportError(target, io) else { return .fail }
                return moveMouse(io, rect.center)
            case .monitorLazyCenter:
                let rect = target.workspace.workspaceMonitorInfo.rect
                if rect.contains(mouse) {
                    return switch args.failIfNoop {
                        case true: .fail
                        case false:
                            .succ(io.err("The mouse already belongs to the monitor. Tip: use --fail-if-noop to exit with non-zero code"))
                    }
                }
                return moveMouse(io, rect.center)
            case .monitorForceCenter:
                return moveMouse(io, target.workspace.workspaceMonitorInfo.rect.center)
        }
    }
}

@MainActor
private func moveMouse(_ io: CmdIo, _ point: CGPoint) -> BinaryExitCode {
    moveMouse(to: point) ? .succ : .fail(io.err("Failed to move mouse"))
}

@MainActor
private func windowSubjectRectOrReportError(_ target: LiveFocus, _ io: CmdIo) async -> Rect? {
    // todo bug it's bad that we operate on the "ax physical" state directly. command seq won't work correctly
    //      focus <direction> command has the similar problem
    if let window: Window = target.windowOrNil {
        // What the user sees (a window can be bigger than its tile and reach beyond the monitor: only the part on the
        // monitor), the tile until the window is laid out
        let observed = window.observedFrame.flatMap { frame in window.nodeMonitorInfo.map { frame.intersection($0.rect) } ?? frame }
        if let rect = observed ?? window.lastAppliedLayoutPhysicalRect {
            return rect
        } else if let rect = try? await window.getAxRect(.nonCancellable) {
            return rect
        } else {
            io.err("Failed to get rect of window '\(window.windowId)'")
            return nil
        }
    } else {
        io.err(noWindowIsFocused)
        return nil
    }
}

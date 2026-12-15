import Common

struct MoveNodeToWorkspaceCommand: Command {
    let args: MoveNodeToWorkspaceCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache: Bool = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        let subjectWs = window.nodeWorkspace
        let targetWorkspace: Workspace
        switch args.target.val {
            case .relative(let nextPrev):
                guard let subjectWs else { return .fail(io.err("Window \(window.windowId) doesn't belong to any workspace")) }
                let ws = getNextPrevWorkspace(
                    current: subjectWs,
                    isNext: nextPrev == .next,
                    wrapAround: args.wrapAround,
                    stdin: args.useStdin ? io.readStdin() : nil,
                    target: target,
                )
                guard let ws = ws.getOrNil(appendErrorTo: &io.stderr) else { return .fail }
                targetWorkspace = ws
            case .direct(let name):
                targetWorkspace = Workspace.get(byName: name.raw)
        }
        return moveWindowToWorkspace(window, targetWorkspace, io, focusFollowsWindow: args.focusFollowsWindow, failIfNoop: args.failIfNoop)
    }
}

@MainActor
func moveWindowToWorkspace(_ window: Window, _ targetWorkspace: Workspace, _ io: CmdIo, focusFollowsWindow: Bool, failIfNoop: Bool, index: Int? = nil) -> BinaryExitCode {
    let source = window.nodeWorkspace
    // The rule of the app is for its windows: a dialog stays with the window that it belongs to, or goes back to it
    if WindowRuleContext.isRunning, let dialogWindow = window.dialogWindow, source != targetWorkspace, dialogWindow.nodeWorkspace != targetWorkspace {
        let message = "Window '\(window.windowId)' is a dialog of window '\(dialogWindow.windowId)': a window rule doesn't move it away from there"
        focusLogger.notice("\(message, privacy: .public)")
        return failIfNoop ? .fail(io.err(message)) : .succ(io.err(message))
    }
    assignAppWorkspace(of: window, targetWorkspace) // A move by the user: the rule of the app moves its windows there
    if source == targetWorkspace {
        return switch failIfNoop {
            case true: .fail
            case false:
                .succ(io.err("Window '\(window.windowId)' already belongs to workspace '\(targetWorkspace.name)'. Tip: use --fail-if-noop to exit with non-zero code"))
        }
    }
    // A scrolling workspace puts it next to the most recent column, like a new window
    if index == nil && !window.isFloating && (config.newWindowPlacement.splitsAnchorWindow || targetWorkspace.rootTilingContainer.layout == .scrolling) {
        window.bindAsNewTilingWindow(to: targetWorkspace)
    } else {
        let targetContainer: NonLeafTreeNodeObject = window.isFloating
            ? targetWorkspace.floatingWindowsContainer
            : targetWorkspace.rootTilingContainer
        window.bind(to: targetContainer, adaptiveWeight: WEIGHT_AUTO, index: index ?? INDEX_BIND_LAST)
    }
    window.takeAlong(from: source)
    // The rule moved it, not the user: it still comes to its window
    if WindowRuleContext.isRunning, window.openedWithoutItsWindowOn != nil { window.openedWithoutItsWindowOn = targetWorkspace }
    return .from(bool: focusFollowsWindow ? window.focusWindow() : true)
}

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
    if WindowRuleContext.isRunning, let dialogWindow = window.followWindowRule(to: targetWorkspace) {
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
    window.move(to: targetWorkspace, index: index)
    return .from(bool: focusFollowsWindow ? window.focusWindow() : true)
}

extension Window {
    /// What the move of a window to another workspace changes in the trees: the window, and what goes along with it
    @MainActor
    func move(to target: Workspace, index: Int? = nil) {
        let source = nodeWorkspace
        // A scrolling workspace puts it next to the most recent column, like a new window
        if index == nil && !isFloating && (config.newWindowPlacement.splitsAnchorWindow || target.rootTilingContainer.layout == .scrolling) {
            bindAsNewTilingWindow(to: target)
        } else {
            let container: NonLeafTreeNodeObject = isFloating ? target.floatingWindowsContainer : target.rootTilingContainer
            bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: index ?? INDEX_BIND_LAST)
        }
        takeAlong(from: source)
    }
}

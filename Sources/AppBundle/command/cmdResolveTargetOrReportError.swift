import Common

extension CmdArgs {
    /// - Parameter isReadOnly: ``Command/isReadOnly``. The workspace is only looked up then, otherwise it's made if it isn't there
    @MainActor
    func resolveTargetOrReportError(_ env: CmdEnv, _ io: CmdIo, isReadOnly: Bool = false) -> LiveFocus? {
        func focus(ofWorkspace name: String, _ source: String) -> LiveFocus? {
            guard let workspace = isReadOnly ? Workspace.existing(byName: name) : Workspace.get(byName: name) else {
                io.err("The workspace '\(name)' \(source) doesn't exist")
                return nil
            }
            return workspace.toLiveFocus()
        }
        // Flags
        if let windowId {
            if let wi = Window.get(byId: windowId) {
                return wi.toLiveFocusOrReportError(io)
            } else {
                io.err("Invalid <window-id> \(windowId) passed to --window-id")
                return nil
            }
        }
        if let workspaceName { return focus(ofWorkspace: workspaceName.raw, "passed to --workspace") }
        // Env
        if let windowId = env.windowId {
            if let wi = Window.get(byId: windowId) {
                return wi.toLiveFocusOrReportError(io)
            } else {
                io.err("Invalid <window-id> \(windowId) specified in \(AEROSPACE_WINDOW_ID) env variable")
                return nil
            }
        }
        if let name = env.workspaceName { return focus(ofWorkspace: name, "specified in \(AEROSPACE_WORKSPACE) env variable") }
        // Real Focus
        return globalFocus
    }
}

extension Window {
    @MainActor
    func toLiveFocusOrReportError(_ io: CmdIo) -> LiveFocus? {
        if let result = toLiveFocusOrNil() {
            return result
        } else {
            io.err("Window \(windowId) doesn't belong to any monitor. And thus can't even define a focused workspace")
            return nil
        }
    }
}

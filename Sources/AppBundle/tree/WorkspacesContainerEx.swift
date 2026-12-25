import Common
import Foundation

extension WorkspacesContainer {
    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool {
        if !bindWorkspace(workspace) { return false }
        if visibleWorkspaceNameOrStale == workspace.name { return true }
        prevVisibleWorkspaceName = visibleWorkspaceNameOrStale
        visibleWorkspaceNameOrStale = workspace.name
        workspaceThatIsElsewhere = nil
        spaceWhenTheFocusLeft = .desktop // MarSpace shows a workspace: the desktop is shown
        return true
    }

    @MainActor func getVisibleWorkspaceOrCreate() -> Workspace {
        if let workspace = child(named: visibleWorkspaceNameOrStale) { return workspace }
        // The screens changed, and it's on another monitor now. Another one stands in for it
        let elsewhere = workspaceThatIsElsewhere ?? visibleWorkspaceNameOrStale
        let standIn = showAnotherWorkspace()
        workspaceThatIsElsewhere = elsewhere
        return standIn
    }

    /// Nobody chose which one: the workspace that the monitor showed is on another one now
    @MainActor func showAnotherWorkspace() -> Workspace {
        let monitor = parent as? Monitor ?? dieT("The workspaces are always on a monitor")
        let workspace = workspaceToShowInstead()
        // It stays where the user sees it. What is on the main monitor without having been put there follows the main monitor
        if workspace.parent !== self { workspace.home = monitor === MonitorNodes.arrangement.main ? nil : monitor.display }
        check(setVisibleWorkspace(workspace), "\(workspace) can't be shown on the monitor (\(monitor.info))")
        return workspace
    }

    /// The workspace that the monitor showed is on it again: the one that stood in for it goes if it's empty and doesn't have the focus. One with windows
    /// stays, also if nobody chose it: it would disappear in front of a user who looks at it
    @MainActor func showTheWorkspaceThatIsBack(focused: Workspace) {
        guard let back = child(named: workspaceThatIsElsewhere),
              let standIn = child(named: visibleWorkspaceNameOrStale), standIn != focused && standIn.isEffectivelyEmpty
        else { return }
        _ = setVisibleWorkspace(back)
    }

    @MainActor func bindWorkspace(_ workspace: Workspace) -> Bool {
        if let assigned = workspace.assignedMonitor, assigned !== parent { return false }
        workspace.bind(to: self, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        return true
    }

    private func child(named name: String?) -> Workspace? {
        guard let name else { return nil }
        return children.lazy.compactMap { $0 as? Workspace }.first { $0.name == name }
    }

    /// The returned workspace is invisible, and the settings don't assign it to another monitor
    @MainActor private func workspaceToShowInstead() -> Workspace {
        if let prev = prevVisibleWorkspaceName.map({ Workspace.get(byName: $0) }),
           !prev.isVisible && prev.parent === self && prev.assignedMonitor == nil
        {
            return prev
        }
        if let candidate = mostRecentChild as? Workspace { return candidate }
        return (1 ... Int.max).lazy
            .map { Workspace.get(byName: String($0)) }
            .first { $0.isEffectivelyEmpty && !$0.isVisible && !config.persistentWorkspaces.contains($0.name) && $0.assignedMonitor == nil }
            .orDie("Can't create empty workspace")
    }
}

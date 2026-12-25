import Common

final class FloatingWindowsContainer: TreeNode, NonLeafTreeNodeObject {
    @MainActor init(parent: Workspace) { super.init(parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
}

final class WorkspacesContainer: TreeNode, NonLeafTreeNodeObject {
    var visibleWorkspaceNameOrStale: String? = nil
    var prevVisibleWorkspaceName: String? = nil
    /// The screens changed, and the workspace that the monitor showed went to another one: the visible one only stands in for it
    var workspaceThatIsElsewhere: String? = nil
    /// What the monitor showed when the focus left it, see ``MonitorInfo/space``
    var spaceWhenTheFocusLeft: MonitorSpace = .desktop
    @MainActor init(parent: Monitor) { super.init(parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST) }

    /// What a change of the tree can change of it besides ``TreeNode/TreeState``
    struct ShownState {
        fileprivate let visible: String?
        fileprivate let previous: String?
        fileprivate let elsewhere: String?
        fileprivate let spaceWhenTheFocusLeft: MonitorSpace
    }

    @MainActor var shownState: ShownState {
        ShownState(
            visible: visibleWorkspaceNameOrStale, previous: prevVisibleWorkspaceName, elsewhere: workspaceThatIsElsewhere,
            spaceWhenTheFocusLeft: spaceWhenTheFocusLeft,
        )
    }

    @MainActor func restore(_ state: ShownState) {
        (visibleWorkspaceNameOrStale, prevVisibleWorkspaceName) = (state.visible, state.previous)
        (workspaceThatIsElsewhere, spaceWhenTheFocusLeft) = (state.elsewhere, state.spaceWhenTheFocusLeft)
    }
}

final class MacosFullscreenWindowsContainer: TreeNode, NonLeafTreeNodeObject {
    @MainActor init(parent: Workspace) { super.init(parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
}

/// The container for macOS windows of hidden apps
final class MacosHiddenAppsWindowsContainer: TreeNode, NonLeafTreeNodeObject {
    @MainActor init(parent: Workspace) { super.init(parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
}

@MainActor let macosMinimizedWindowsContainer = MacosMinimizedWindowsContainer()
final class MacosMinimizedWindowsContainer: TreeNode, NonLeafTreeNodeObject {
    @MainActor fileprivate init() { super.init(parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
}

@MainActor let macosPopupWindowsContainer = MacosPopupWindowsContainer()
/// The container for macOS objects that are windows from AX perspective but from human perspective they are not even
/// dialogs. E.g. Sonoma (macOS 14) keyboard layout switch
final class MacosPopupWindowsContainer: TreeNode, NonLeafTreeNodeObject {
    @MainActor fileprivate init() { super.init(parent: NilTreeNode.instance, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
}

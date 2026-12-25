import AppKit
import Common

/// Runs `change` on the trees of `workspaces` and takes it back: afterwards the trees are exactly as they were, the same
/// nodes with the same weights, the same most recent children and binding generations, and the rects of the last layout.
/// A drop of a dragged window is tried this way to show where the window goes (see `WindowDrop.tiles(of:)`): with the
/// change, the normalization and the layout that the drop gets, not with something that only looks like them. The places of the
/// windows for a picture come from it too (see `Workspace.placesOfTheWindows(pixels:)`).
///
/// The layout leaves the window that is dragged or resized with the mouse alone. A try gives it its tile like any other one.
///
/// `change` can't await: no session sees the trees that are tried. It must not send frames (lay out with
/// `Workspace.tilesOnTheScreen()`, not with `layoutWorkspace()`), and it changes only the nodes of the workspaces, which one each monitor shows,
/// which ones there are and their homes, the focus and the minimized windows (a window that leaves its place gives its weight back to its dwindle split anchor, which may be
/// minimized, see `returnWeightToDwindleSplitAnchor()`)
/// - Parameter gaps: what is tried is laid out with them. nil: with those of the engine
@MainActor
func tryOut<T>(_ workspaces: [Workspace], gaps: Gaps? = nil, _ change: () -> T) -> T {
    MonitorNodes.arrangeIfNeeded() // Not in the middle of it: the nodes of the monitors aren't taken back
    var nodes: [TreeNode] = []
    var seen: Set<ObjectIdentifier> = []
    func collect(_ node: TreeNode) {
        guard seen.insert(ObjectIdentifier(node)).inserted else { return }
        nodes.append(node)
        for child in node.children { collect(child) }
    }
    for workspace in workspaces {
        collect(workspace)
        // A window that is bound is the most recent child up to the monitor
        for parent in workspace.parents where seen.insert(ObjectIdentifier(parent)).inserted { nodes.append(parent) }
    }
    collect(macosMinimizedWindowsContainer)
    for monitor in Monitor.all { // Also one that has no workspace yet
        for node in [monitor] + monitor.children where seen.insert(ObjectIdentifier(node)).inserted { nodes.append(node) }
    }
    let trees = nodes.map { ($0, $0.treeState) }
    let shapes = nodes.compactMap { $0 as? TilingContainer }.map { ($0, $0.shapeState) }
    let places = nodes.compactMap { $0 as? Window }.map { ($0, $0.placeState) }
    let shown = nodes.compactMap { $0 as? WorkspacesContainer }.map { ($0, $0.shownState) }
    let all = Workspace.all
    let homes = all.map { ($0, $0.home) }
    let memories = workspaceLayoutMemories // The next step of the cascade of a floating workspace
    let manipulated = currentlyManipulatedWithMouseWindowId
    currentlyManipulatedWithMouseWindowId = nil
    let gapsOfTheEngine = config.gaps
    if let gaps { config.gaps = gaps }
    defer {
        config.gaps = gapsOfTheEngine
        currentlyManipulatedWithMouseWindowId = manipulated
        // The nodes that the change created aren't referenced by these anymore, and go away
        for (node, state) in trees { node.restore(state) }
        for (container, state) in shapes { container.restore(state) }
        for (window, state) in places { window.restore(state) }
        for (container, state) in shown { container.restore(state) }
        Workspace.restore(all: all)
        for (workspace, home) in homes { workspace.home = home }
        workspaceLayoutMemories = memories
    }
    return keepingTheFocus(change)
}

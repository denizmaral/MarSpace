import AppKit
import Common

/// The workspaces by name, and in the order of their names: a workspace is in both or in neither. `Workspace.all` is
/// read many times per session, it isn't sorted every time
@MainActor private enum Registry {
    private static var byName: [String: Workspace] = [:]
    private(set) static var sorted: [Workspace] = []

    static subscript(name: String) -> Workspace? { byName[name] }

    static func insert(_ workspace: Workspace) {
        check(byName.updateValue(workspace, forKey: workspace.name) == nil, "\(workspace.name) is already registered")
        // After the workspaces of an equal name (logical segments: "1" and "01"), in the order they were created
        sorted.insert(workspace, at: sorted.firstIndex { workspace < $0 } ?? sorted.endIndex)
    }

    /// These and no others, in their order
    static func restore(_ workspaces: [Workspace]) {
        if sorted.elementsEqual(workspaces, by: ===) { return }
        (byName, sorted) = (Dictionary(uniqueKeysWithValues: workspaces.map { ($0.name, $0) }), workspaces)
    }

    /// All at once: one pass over `sorted`, however many there are
    static func remove(_ workspaces: [Workspace]) {
        for workspace in workspaces {
            check(byName.removeValue(forKey: workspace.name) != nil, "\(workspace.name) isn't registered")
        }
        let removed = Set(workspaces.map(ObjectIdentifier.init))
        sorted.removeAll { removed.contains(ObjectIdentifier($0)) }
    }
}

final class Workspace: TreeNode, NonLeafTreeNodeObject, Hashable, Comparable {
    let name: String
    nonisolated private let nameLogicalSegments: StringLogicalSegments
    /// The display where the user wants it, also while that one is away. nil: the main monitor, whichever that is. Where the workspace is follows
    /// from it (see ``placeWorkspaces()``). Written when the user moves it (``MonitorInfo/takeWorkspace(_:)``), and when a monitor takes it
    /// to have one to show (``WorkspacesContainer/showAnotherWorkspace()``). After the lock screen, it gets back the one that it had (`FrozenWorkspace`)
    var home: DisplayId? = nil

    @MainActor private init(_ name: String) {
        self.name = name
        self.nameLogicalSegments = name.toLogicalSegments()
        let container = Self.monitorToBeOn(name, home: nil).getWorkspacesContainerOrCreate()
        super.init(parent: container, adaptiveWeight: 0, index: 0)
    }

    /// Sorted by name
    @MainActor static var all: [Workspace] { Registry.sorted }

    /// - Parameter workspaces: ``all`` as it was. Only for `tryOut`: a change that is taken back may have made new ones
    @MainActor static func restore(all workspaces: [Workspace]) { Registry.restore(workspaces) }

    /// For who only asks: ``get(byName:)`` makes the workspace, and it stays until a session that changes the model collects it
    @MainActor static func existing(byName name: String) -> Workspace? { Registry[name] }

    @MainActor static func get(byName name: String) -> Workspace {
        if let existing = existing(byName: name) {
            return existing
        } else {
            let workspace = Workspace(name)
            Registry.insert(workspace)
            return workspace
        }
    }

    nonisolated static func < (lhs: Workspace, rhs: Workspace) -> Bool {
        lhs.nameLogicalSegments < rhs.nameLogicalSegments
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        tilingRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Workspace")
    }

    @MainActor
    var description: String {
        let description = [
            ("name", name),
            ("isVisible", String(isVisible)),
            ("isEffectivelyEmpty", String(isEffectivelyEmpty)),
            ("doKeepAlive", String(config.persistentWorkspaces.contains(name))),
        ].map { "\($0.0): \(String(describing: $0.1).singleQuoted)" }.joined(separator: ", ")
        return "Workspace(\(description))"
    }

    /// Every workspace goes to the monitor where it belongs, by the monitors that there are, the settings, and its home (see ``monitorToBeOn``). The one
    /// that is there stays untouched. It's no use of a workspace: the ones that come are less recent than those that are there, in the order
    /// that they had
    /// - Returns: how many went to another monitor
    @MainActor @discardableResult static func placeWorkspaces() -> Int {
        let moves = all.compactMap { workspace -> (workspace: Workspace, to: WorkspacesContainer)? in
            let container = workspace.monitorToBeOn.getWorkspacesContainerOrCreate()
            return workspace.parent === container ? nil : (workspace, container)
        }
        if moves.isEmpty { return 0 }
        var recency: [ObjectIdentifier: Int] = [:]
        var sources: Set<ObjectIdentifier> = []
        for case let source as WorkspacesContainer in moves.map(\.workspace.parent) where sources.insert(ObjectIdentifier(source)).inserted {
            for (index, workspace) in source._mruChildren.enumerated() { recency[ObjectIdentifier(workspace)] = index }
        }
        for move in moves.sortedBy({ recency[ObjectIdentifier($0.workspace)] ?? .max }) {
            move.workspace.bind(to: move.to, adaptiveWeight: 1, index: INDEX_BIND_LAST, recency: .least)
        }
        return moves.count
    }

    @MainActor static func garbageCollectUnusedWorkspaces() {
        let kept = Set(config.persistentWorkspaces).union(config.workspaceToMonitorForceAssignment.keys)
        for name in kept {
            _ = get(byName: name) // Make sure that all persistent and all assigned workspaces are "cached"
        }
        let focus = globalFocus
        let garbage = Registry.sorted.filter { workspace in
            !kept.contains(workspace.name) &&
                workspace.isEffectivelyEmpty &&
                !workspace.isVisible &&
                workspace.name != focus.workspace.name
        }
        Registry.remove(garbage)
        for workspace in garbage {
            workspace.unbindFromParent()
        }
    }

    nonisolated static func == (lhs: Workspace, rhs: Workspace) -> Bool {
        check((lhs === rhs) == (lhs.name == rhs.name), "lhs: \(lhs) rhs: \(rhs)")
        return lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

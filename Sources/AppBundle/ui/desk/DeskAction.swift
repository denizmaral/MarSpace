import AppKit
import Common

/// What a click, a drop or a key on a picture of the desk asks for. It only says which command does it: all that belongs to a change of
/// the windows (the dialogs that go along, the closed windows cache, the refresh) comes with the command
enum DeskAction: Equatable {
    case goToWorkspace(String)
    case goToWindow(OpaqueWindowId)
    case moveWindow(OpaqueWindowId, toWorkspace: String)
    case moveWorkspace(String, toMonitor: MonitorPosition)
    case setLayout(WorkspaceLayout, ofWorkspace: String)

    /// nil: there is no such monitor anymore, or no workspace can have that name. A window that is gone is refused by its command
    @MainActor
    var command: (any Command)? {
        func workspace(_ name: String) -> WorkspaceName? { try? WorkspaceName.parse(name).get() }
        switch self {
            case .goToWorkspace(let name):
                return workspace(name).map { WorkspaceCommand(args: WorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.direct($0)))) }
            case .goToWindow(let window):
                return FocusCommand(args: FocusCmdArgs(rawArgs: [], windowId: window))
            case .moveWindow(let window, let name):
                return workspace(name).map {
                    MoveNodeToWorkspaceCommand(args: MoveNodeToWorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.direct($0))).with(\.windowId, window))
                }
            case .moveWorkspace(let name, let position):
                // By its place in the row of the monitors: two equal displays have the same name
                guard let workspace = workspace(name), let index = globalSortedMonitorInfos.firstIndex(where: { $0.position == position }) else { return nil }
                return MoveWorkspaceToMonitorCommand(args: MoveWorkspaceToMonitorCmdArgs(rawArgs: [])
                    .with(\.target, .initialized(.patterns([.sequenceNumber(index + 1)]))).with(\.workspaceName, workspace))
            case .setLayout(let layout, let name):
                return workspace(name).map { WorkspaceLayoutCommand(args: WorkspaceLayoutCmdArgs(rawArgs: [], cycle: [layout]).with(\.workspaceName, $0)) }
        }
    }

    /// In a session of its own. nil: there was nothing to do it with, or MarSpace is disabled. Otherwise a command that refuses says why
    @MainActor
    @discardableResult
    func run() async throws -> CmdResult? {
        guard let token: RunSessionGuard = .isServerEnabled else { return nil }
        return try await runLightSession(.deskAction, token) { await command?.run(.defaultEnv, .emptyStdin) }
    }

    /// For who doesn't show the answer
    @MainActor
    func start() {
        Task.startUnstructured { @MainActor in try await run() }
    }
}

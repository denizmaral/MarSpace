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
    /// - Parameter isInMarSpace: the user is in a window of MarSpace. If the window that is moved had the focus, another one gets it, and the
    ///   user goes on where they are all the same
    @MainActor
    @discardableResult
    func run(isInMarSpace: Bool = NSApplication.shared.isActive) async throws -> CmdResult? {
        guard let token: RunSessionGuard = .isServerEnabled else { return nil }
        let event = RefreshSessionEvent.deskAction(keepsTheKeyboard: !goesThere && isInMarSpace)
        return try await runLightSession(event, token) { await command?.run(.defaultEnv, .emptyStdin) }
    }

    /// What the user is told about the answer of ``run(isInMarSpace:)``. A command speaks to who typed it: that the window of a picture was
    /// closed meanwhile is said here. nil: it's done
    @MainActor
    func refusal(_ result: CmdResult) -> String? {
        if result.exitCode.rawValue == EXIT_CODE_ZERO { return nil }
        if let window, Window.get(byId: window) == nil { return "This window is closed already" }
        return result.stderr.joined(separator: "\n")
    }

    private var window: OpaqueWindowId? {
        switch self {
            case .goToWindow(let window), .moveWindow(let window, _): window
            case .goToWorkspace, .moveWorkspace, .setLayout: nil
        }
    }

    /// The user leaves the picture for what is on the screen
    var goesThere: Bool {
        switch self {
            case .goToWorkspace, .goToWindow: true
            case .moveWindow, .moveWorkspace, .setLayout: false
        }
    }

    /// For who doesn't show the answer
    @MainActor
    func start() {
        Task.startUnstructured { @MainActor in try await run() }
    }
}

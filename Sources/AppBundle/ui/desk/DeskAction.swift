import AppKit
import Common

/// What a click, a drop or a key on a picture of the desk asks for. It only says who does it: a command, with all that belongs to a change of
/// the windows (the dialogs that go along, the closed windows cache, the refresh), or, for a drop at a place among the tiles, the ``WindowDrop`` of a
/// drag on the screen
enum DeskAction: Equatable {
    case goToWorkspace(String)
    case goToWindow(OpaqueWindowId)
    case moveWindow(OpaqueWindowId, toWorkspace: String)
    /// To this place among the tiles, on its workspace or on another one
    case placeWindow(OpaqueWindowId, WindowDrop)
    case moveWorkspace(String, toMonitor: MonitorPosition)
    case setLayout(WorkspaceLayout, ofWorkspace: String)

    /// What became of it. Nothing that the user asks for is dropped without a reason
    enum Outcome: Equatable {
        case done
        case refused(Refusal)
    }

    enum Refusal: Error, Equatable {
        case marSpaceIsOff
        case monitorIsGone
        case windowIsClosed
        case placeIsGone
        case workspaceIsKept
        /// What the command said, or the name of the workspace is no name
        case words(String)

        var message: String {
            switch self {
                case .marSpaceIsOff: "\(aeroSpaceAppName) is off. Turn it on first"
                case .monitorIsGone: "This monitor isn't connected anymore"
                case .windowIsClosed: "This window is closed already"
                case .placeIsGone: "The windows there have changed meanwhile"
                case .workspaceIsKept: "Your settings keep this workspace on its monitor"
                case .words(let words): words.isEmpty ? "That isn't possible now" : words
            }
        }
    }

    /// nil: a drop at a place among the tiles, which is no command (see ``perform()``). A window that is gone is refused by its command
    @MainActor
    var command: (any Command)? {
        get throws(Refusal) {
            func workspace(_ name: String) throws(Refusal) -> WorkspaceName {
                switch WorkspaceName.parse(name) {
                    case .success(let name): return name
                    case .failure(let message): throw .words(message)
                }
            }
            switch self {
                case .goToWorkspace(let name):
                    return WorkspaceCommand(args: WorkspaceCmdArgs(rawArgs: []).with(\.target, .initialized(.direct(try workspace(name)))))
                case .goToWindow(let window):
                    return FocusCommand(args: FocusCmdArgs(rawArgs: [], windowId: window))
                case .moveWindow(let window, let name):
                    return MoveNodeToWorkspaceCommand(args: MoveNodeToWorkspaceCmdArgs(rawArgs: [])
                        .with(\.target, .initialized(.direct(try workspace(name)))).with(\.windowId, window))
                case .placeWindow: return nil
                case .moveWorkspace(let name, let position):
                    // By its place in the row of the monitors: two equal displays have the same name
                    guard let index = globalSortedMonitorInfos.firstIndex(where: { $0.position == position }) else { throw .monitorIsGone }
                    return MoveWorkspaceToMonitorCommand(args: MoveWorkspaceToMonitorCmdArgs(rawArgs: [])
                        .with(\.target, .initialized(.patterns([.sequenceNumber(index + 1)]))).with(\.workspaceName, try workspace(name)))
                case .setLayout(let layout, let name):
                    return WorkspaceLayoutCommand(args: WorkspaceLayoutCmdArgs(rawArgs: [], cycle: [layout]).with(\.workspaceName, try workspace(name)))
            }
        }
    }

    /// In a session of its own
    /// - Parameter isInMarSpace: the user is in a window of MarSpace. If the window that is moved had the focus, another one gets it, and the
    ///   user goes on where they are all the same
    @MainActor
    @discardableResult
    func run(isInMarSpace: Bool = NSApplication.shared.isActive) async throws -> Outcome {
        guard let token: RunSessionGuard = .isServerEnabled else { return .refused(.marSpaceIsOff) }
        let event = RefreshSessionEvent.deskAction(keepsTheKeyboard: !goesThere && isInMarSpace)
        return try await runLightSession(event, token) { await perform() }
    }

    /// What the session of ``run(isInMarSpace:)`` is for
    @MainActor
    func perform() async -> Outcome {
        do throws(Refusal) {
            if let command = try command {
                let result = await command.run(.defaultEnv, .emptyStdin)
                // A command speaks to who typed it: that the window of a picture was closed meanwhile is said here
                if result.exitCode.rawValue != EXIT_CODE_ZERO {
                    throw isWindowClosed ? .windowIsClosed : isWorkspaceKept ? .workspaceIsKept : .words(result.stderr.joined(separator: "\n"))
                }
            } else if case .placeWindow(let id, let drop) = self {
                guard changeTheTrees() else { throw isWindowClosed ? .windowIsClosed : .placeIsGone }
                dragLogger.notice("on the map: window \(id.description, privacy: .public) \(drop.logDescription, privacy: .public)")
                if let window = Window.get(byId: id) { MoveFlash.shared.flashAfterLayout(drop.movedWindows(window)) }
                resetClosedWindowsCache()
                await refreshModel_nonCancellable()
            }
            return .done
        } catch {
            return .refused(error)
        }
    }

    /// Only what a drop changes in the trees, also for the picture of what comes out (see ``DeskPicture/after(_:places:)``)
    /// - Returns: false: nothing. The window is gone or there already, the place is gone, or the settings keep the workspace on its monitor
    @MainActor
    func changeTheTrees() -> Bool {
        switch self {
            case .moveWindow(let id, let name):
                guard let window = Window.get(byId: id), let source = window.nodeWorkspace,
                      let target = Workspace.all.first(where: { $0.name == name }), target !== source
                else { return false }
                window.move(to: target)
                return true
            case .placeWindow(let id, let drop):
                guard let window = Window.get(byId: id), drop.canApply(to: window) else { return false }
                drop.applyKeepingTheFocus(to: window)
                return true
            case .moveWorkspace(let name, let position):
                guard let workspace = Workspace.all.first(where: { $0.name == name }), workspace.workspaceMonitorInfo.position != position,
                      let monitor = globalSortedMonitorInfos.first(where: { $0.position == position })
                else { return false }
                return monitor.takeWorkspace(workspace)
            case .goToWorkspace, .goToWindow, .setLayout: return false
        }
    }

    @MainActor
    private var isWindowClosed: Bool {
        switch self {
            case .goToWindow(let window), .moveWindow(let window, _), .placeWindow(let window, _): Window.get(byId: window) == nil
            case .goToWorkspace, .moveWorkspace, .setLayout: false
        }
    }

    /// The only reason why a monitor that is connected doesn't get it
    @MainActor
    private var isWorkspaceKept: Bool {
        guard case .moveWorkspace(let name, _) = self else { return false }
        return Workspace.all.first { $0.name == name }?.forceAssignedMonitorInfo != nil
    }

    /// The user leaves the picture for what is on the screen
    var goesThere: Bool {
        switch self {
            case .goToWorkspace, .goToWindow: true
            case .moveWindow, .placeWindow, .moveWorkspace, .setLayout: false
        }
    }

    /// For who doesn't show the answer
    @MainActor
    func start() {
        Task.startUnstructured { @MainActor in try await run() }
    }
}

@testable import AppBundle
import AppKit
import Common
import Testing

/// What a gesture on a picture of the desk does. The commands themselves have tests of their own
@MainActor
@Suite(.serializedGlobally)
struct DeskActionTest {
    private let a: Workspace
    private let b: Workspace

    init() {
        setUpWorkspacesForTests()
        (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        #expect(a.focusWorkspace())
    }

    /// The command that the user could have typed
    @Test func testTheCommandOfAnAction() throws {
        let actions: [(DeskAction, commandLine: String)] = [
            (.goToWorkspace("b"), "workspace b"),
            (.goToWindow(7), "focus --window-id 7"),
            (.moveWindow(7, toWorkspace: "b"), "move-node-to-workspace --window-id 7 b"),
            (.moveWorkspace("b", toMonitor: .ofMainMonitor), "move-workspace-to-monitor --workspace b 1"),
            (.setLayout(.scrolling, ofWorkspace: "b"), "workspace-layout --workspace b scrolling"),
        ]
        for (action, commandLine) in actions {
            let command = try #require(action.command)
            #expect(Shell.cmd(command).strictEquals(parseCommand(commandLine).cmdOrDie), "\(command) is not \(commandLine)")
        }
    }

    @Test func testNoWorkspaceHasAReservedName() {
        #expect(DeskAction.goToWorkspace("next").command == nil) // Not the next one
    }

    @Test func testAWindowGoesToAnotherWorkspace() async {
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let result = await DeskAction.moveWindow(1, toWorkspace: "b").command?.run(.defaultEnv, .emptyStdin)
        assertEquals(result?.exitCode.rawValue, 0)
        assertEquals(window.nodeWorkspace, b)
        assertEquals(globalFocus.workspace, a) // The user stays
    }

    /// Closed while it was dragged: refused with words, and nothing moves
    @Test func testAWindowThatIsGone() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        for action in [DeskAction.moveWindow(2, toWorkspace: "b"), .goToWindow(2)] {
            let result = try #require(await action.command?.run(.defaultEnv, .emptyStdin))
            assertEquals(action.refusal(result), "This window is closed already")
        }
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        #expect(b.isEffectivelyEmpty)
    }

    /// The other window was closed between the last picture and the drop
    @Test func testAPlaceThatIsGone() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: a.rootTilingContainer)
        let action = DeskAction.placeWindow(1, .swap(other))
        other.unbindFromParent()
        let result = try #require(await action.perform())
        assertEquals(action.refusal(result), "The windows there have changed meanwhile")
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    /// The settings keep the workspace on its monitor: the command has the words
    @Test func testARefusalInTheWordsOfTheCommand() async throws {
        setTestMonitorSizes(Array(repeating: CGSize(width: 1920, height: 1080), count: 2))
        gcMonitors()
        config.workspaceToMonitorForceAssignment = ["b": [.sequenceNumber(1)]]
        TestWindow.new(id: 1, parent: b.rootTilingContainer)
        let action = DeskAction.moveWorkspace("b", toMonitor: globalSortedMonitorInfos[1].position)
        let result = try #require(await action.command?.run(.defaultEnv, .emptyStdin))
        assertEquals(action.refusal(result), result.stderr.joined(separator: "\n"))
        #expect(action.refusal(result)?.contains("b") == true)
        assertEquals(DeskAction.goToWorkspace("b").refusal(CmdResult(stdout: [], stderr: [], exitCode: .succ)), nil)
    }

    /// The test monitors are equal displays: same name, same size
    @Test func testAWorkspaceGoesToTheMeantOneOfEqualMonitors() async {
        setTestMonitorSizes(Array(repeating: CGSize(width: 1920, height: 1080), count: 3))
        gcMonitors()
        TestWindow.new(id: 1, parent: b.rootTilingContainer)
        let monitors = globalSortedMonitorInfos
        assertEquals(monitors.count, 3)
        for monitor in monitors.reversed() {
            let result = await DeskAction.moveWorkspace("b", toMonitor: monitor.position).command?.run(.defaultEnv, .emptyStdin)
            assertEquals(result?.exitCode.rawValue, 0)
            assertEquals(b.workspaceMonitorInfo.position, monitor.position)
        }
        setTestMonitorSizes([CGSize(width: 1920, height: 1080)]) // Unplugged while the menu was open
        gcMonitors()
        #expect(DeskAction.moveWorkspace("b", toMonitor: monitors[2].position).command == nil)
    }

    /// The window that had the focus is moved: the next one gets the focus of MarSpace, but the keyboard only if the user isn't in the
    /// window of MarSpace
    @Test(arguments: [true, false])
    func testWhoGetsTheKeyboardAfterAMove(isInMarSpace: Bool) async throws {
        let (moved, next) = (TestWindow.new(id: 1, parent: a.rootTilingContainer), TestWindow.new(id: 2, parent: a.rootTilingContainer))
        #expect(moved.focusWindow())
        moved.nativeFocus()
        let result = try await DeskAction.moveWindow(1, toWorkspace: "b").run(isInMarSpace: isInMarSpace)
        assertEquals(result?.exitCode.rawValue, 0)
        assertEquals(moved.nodeWorkspace?.name, "b") // The session made it again: it was empty
        assertEquals(globalFocus.windowOrNil, next)
        assertEquals(TestApp.shared.focusedWindow, isInMarSpace ? moved : next)
    }

    /// The user leaves the window of MarSpace for that one
    @Test func testGoingToAWindowGivesItTheKeyboard() async throws {
        let (first, second) = (TestWindow.new(id: 1, parent: a.rootTilingContainer), TestWindow.new(id: 2, parent: b.rootTilingContainer))
        #expect(first.focusWindow())
        first.nativeFocus()
        _ = try await DeskAction.goToWindow(2).run(isInMarSpace: true)
        assertEquals(globalFocus.workspace, b)
        assertEquals(TestApp.shared.focusedWindow, second)
    }

    /// Otherwise a window that comes back (after the lock screen) went to where it was before the move
    @Test func testAMoveForgetsWhereTheClosedWindowsWere() async throws {
        defer { resetClosedWindowsCache() }
        let (moved, closed) = (TestWindow.new(id: 1, parent: a.rootTilingContainer), TestWindow.new(id: 2, parent: a.rootTilingContainer))
        #expect(moved.focusWindow())
        cacheClosedWindowIfNeeded()
        _ = try await DeskAction.moveWindow(1, toWorkspace: "b").run(isInMarSpace: true)
        #expect(try await !restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: closed))
    }

    @Test func testNothingHappensWhileMarSpaceIsDisabled() async throws {
        EngineState.shared.isEnabled = false
        defer { EngineState.shared.isEnabled = true }
        let result = try await DeskAction.goToWorkspace("b").run()
        #expect(result == nil)
        assertEquals(globalFocus.workspace, a)
    }
}

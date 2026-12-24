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
            let command = try #require(try action.command)
            #expect(Shell.cmd(command).strictEquals(parseCommand(commandLine).cmdOrDie), "\(command) is not \(commandLine)")
        }
    }

    @Test func testNoWorkspaceHasAReservedName() async throws {
        guard case .refused(.words(let words)) = await DeskAction.goToWorkspace("next").perform() else { throw "It went to the next one" }
        #expect(words.contains("next"))
    }

    @Test func testAWindowGoesToAnotherWorkspace() async {
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        assertEquals(await DeskAction.moveWindow(1, toWorkspace: "b").perform(), .done)
        assertEquals(window.nodeWorkspace, b)
        assertEquals(globalFocus.workspace, a) // The user stays
    }

    /// Closed while it was dragged: refused with words, and nothing moves
    @Test func testAWindowThatIsGone() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        for action in [DeskAction.moveWindow(2, toWorkspace: "b"), .goToWindow(2), .placeWindow(2, .edge(a, .left))] {
            assertEquals(await action.perform(), .refused(.windowIsClosed))
        }
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        #expect(b.isEffectivelyEmpty)
    }

    /// The other window was closed between the last picture and the drop
    @Test func testAPlaceThatIsGone() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: a.rootTilingContainer)
        other.unbindFromParent()
        assertEquals(await DeskAction.placeWindow(1, .swap(other)).perform(), .refused(.placeIsGone))
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    /// The settings keep the workspace on its monitor: the command has the words
    @Test func testARefusalInTheWordsOfTheCommand() async throws {
        setTestMonitorSizes(Array(repeating: CGSize(width: 1920, height: 1080), count: 2))
        gcMonitors()
        config.workspaceToMonitorForceAssignment = ["b": [.sequenceNumber(1)]]
        TestWindow.new(id: 1, parent: b.rootTilingContainer)
        let action = DeskAction.moveWorkspace("b", toMonitor: globalSortedMonitorInfos[1].position)
        let result = try #require(await (try action.command)?.run(.defaultEnv, .emptyStdin))
        #expect(!result.stderr.isEmpty)
        assertEquals(await action.perform(), .refused(.words(result.stderr.joined(separator: "\n"))))
    }

    /// The test monitors are equal displays: same name, same size
    @Test func testAWorkspaceGoesToTheMeantOneOfEqualMonitors() async {
        setTestMonitorSizes(Array(repeating: CGSize(width: 1920, height: 1080), count: 3))
        gcMonitors()
        TestWindow.new(id: 1, parent: b.rootTilingContainer)
        let monitors = globalSortedMonitorInfos
        assertEquals(monitors.count, 3)
        for monitor in monitors.reversed() {
            assertEquals(await DeskAction.moveWorkspace("b", toMonitor: monitor.position).perform(), .done)
            assertEquals(b.workspaceMonitorInfo.position, monitor.position)
        }
        setTestMonitorSizes([CGSize(width: 1920, height: 1080)]) // Unplugged while the menu was open
        gcMonitors()
        assertEquals(await DeskAction.moveWorkspace("b", toMonitor: monitors[2].position).perform(), .refused(.monitorIsGone))
    }

    /// The window that had the focus is moved: the next one gets the focus of MarSpace, but the keyboard only if the user isn't in the
    /// window of MarSpace
    @Test(arguments: [(true, 1), (false, 2)] as [(Bool, OpaqueWindowId)])
    func testWhoGetsTheKeyboardAfterAMove(isInMarSpace: Bool, _ expected: OpaqueWindowId) async throws {
        let (moved, next) = (TestWindow.new(id: 1, parent: a.rootTilingContainer), TestWindow.new(id: 2, parent: a.rootTilingContainer))
        #expect(moved.focusWindow())
        moved.nativeFocus()
        assertEquals(try await DeskAction.moveWindow(1, toWorkspace: "b").run(isInMarSpace: isInMarSpace), .done)
        assertEquals(moved.nodeWorkspace?.name, "b") // The session made it again: it was empty
        assertEquals(globalFocus.windowOrNil, next)
        assertEquals(TestApp.shared.focusedWindow?.windowId, expected)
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
        assertEquals(try await DeskAction.goToWorkspace("b").run(), .refused(.marSpaceIsOff))
        assertEquals(globalFocus.workspace, a)
    }
}

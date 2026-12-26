@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// The shortcuts that focus and move in a direction go on to the monitor there, once the workspace has nothing more in that direction
@MainActor
@Suite(.serializedGlobally)
struct NextMonitorTest {
    private let left: Workspace
    private let right: Workspace

    /// Two windows side by side on each of two monitors: 1 and 2, 3 and 4. Window 2 has the focus, 4 was used last on its monitor
    init() {
        setUpWorkspacesForTests()
        let size = CGSize(width: 1920, height: 1080)
        setTestMonitorSizes([size, size])
        gcMonitors()
        (left, right) = (Workspace.get(byName: "left"), Workspace.get(byName: "right"))
        #expect(globalSortedMonitorInfos[0].takeWorkspace(left))
        #expect(globalSortedMonitorInfos[1].takeWorkspace(right))
        for id in 3 ... 4 { _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: right.rootTilingContainer).focusWindow() }
        for id in 1 ... 2 { _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: left.rootTilingContainer).focusWindow() }
    }

    private var focused: OpaqueWindowId? { globalFocus.windowOrNil?.windowId }

    private func press(_ action: Action) async {
        guard case .cmd(let commands) = action.command else { Issue.record("\(action) has no command"); return }
        await $refreshSessionEvent.withValue(.hotkeyBinding) { _ = await commands.run(.defaultEnv, .emptyStdin) }
    }

    /// As if both were one: the nearest window, not the last used one. The same way back
    @Test func testTheFocusGoesThroughTheWindowsOfBoth() async {
        var way: [OpaqueWindowId?] = []
        for direction in [CardinalDirection.right, .right, .right, .left, .left, .left, .left] {
            await press(.focus(direction))
            way.append(focused)
        }
        assertEquals(way, [3, 4, 4, 3, 2, 1, 1])
    }

    /// Only one of its windows is in sight: that one
    @Test func testTheFocusComesToTheWindowThatFillsTheWorkspace() async {
        Window.get(byId: 4)?.isFullscreen = true
        await press(.focus(.right))
        assertEquals(focused, 4)
    }

    /// The Space of a window in macOS fullscreen covers the tiles, also while a dialog over that window was used last
    @Test func testTheFocusComesToTheDialogOverAWindowInMacosFullscreen() async {
        TestWindow.new(id: 5, parent: right.macOsNativeFullscreenWindowsContainer)
        let dialog = TestWindow.new(id: 6, parent: right.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 6, isModal: false, mainWindow: 5, lastFocused: nil)
        dialog.markAsMostRecentChild()
        await press(.focus(.right))
        assertEquals(focused, 6)
    }

    /// The first column can be far beside the screen: the strip stays where it is
    @Test func testTheFocusComesToTheLastUsedColumn() async {
        right.rootTilingContainer.layout = .scrolling
        await press(.focus(.right))
        assertEquals(focused, 4)
    }

    /// Around from the last one to the first one, by the same rules: the nearest window, or the one in sight
    @Test func testAroundAllMonitorsTheSameWindowGetsTheFocus() async {
        func pressAround() async -> OpaqueWindowId? {
            #expect(Window.get(byId: 4)?.focusWindow() == true)
            await parseCommand("focus --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right")
                .cmdOrDie.run(.defaultEnv, .emptyStdin)
            return focused
        }
        assertEquals(await pressAround(), 1)
        #expect(Window.get(byId: 2)?.focusWindow() == true)
        left.rootTilingContainer.layout = .scrolling
        assertEquals(await pressAround(), 2)
        left.rootTilingContainer.layout = .tiles
        Window.get(byId: 2)?.isFullscreen = true
        assertEquals(await pressAround(), 2)
    }

    /// With one monitor, around means around its workspace, also where the columns go on beside the screen
    @Test func testAroundTheOnlyMonitor() async {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080)])
        gcMonitors()
        #expect(left.focusWorkspace())
        left.rootTilingContainer.layout = .scrolling
        await parseCommand("focus --boundaries all-monitors-outer-frame --boundaries-action wrap-around-all-monitors right")
            .cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(focused, 1)
    }

    /// A floating window over it was used last: it gets the focus, and what is behind it stays as it is
    @Test func testTheFocusEndsNoFullscreen() async throws {
        let filling = try #require(Window.get(byId: 4))
        filling.isFullscreen = true
        let floating = TestWindow.new(id: 5, parent: right.floatingWindowsContainer)
        floating.markAsMostRecentChild()
        await press(.focus(.right))
        assertEquals(focused, 5)
        try await right.layoutWorkspace()
        #expect(filling.isFullscreen)
    }

    /// It has no tiles: the last used window, wherever it is
    @Test func testTheFocusComesToAFloatingWorkspace() async {
        await parseCommand("workspace-layout --workspace right floating").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await refreshModel_nonCancellable()
        #expect(right.rootTilingContainer.allInhabitedLeafWindowsRecursive.isEmpty)
        await press(.focus(.right))
        assertEquals(focused, 4)
    }

    @Test func testTheFocusGoesOnToAnEmptyWorkspace() async {
        let empty = Workspace.get(byName: "empty")
        #expect(globalSortedMonitorInfos[1].takeWorkspace(empty))
        await press(.focus(.right))
        assertEquals(globalFocus.workspace, empty)
        await press(.focus(.left))
        assertEquals(focused, 2)
    }

    /// It comes in at the side that it comes from, and the opposite direction brings it back to where it was
    @Test func testAMoveGoesOnAndBack() async {
        await press(.move(.right))
        assertEquals(left.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(right.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(3), .window(4)]))
        assertEquals(focused, 2)
        await press(.move(.left))
        assertEquals(left.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(right.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(4)]))
    }

    /// Three windows, as dwindle places them. One of a column at the edge has nothing beside it either
    @Test func testAWindowOfAColumnGoesOnAtOnce() async {
        addColumn(at: INDEX_BIND_LAST)
        await press(.move(.right))
        assertEquals(right.rootTilingContainer.layoutDescription, .h_tiles([.window(7), .window(3), .window(4)]))
        assertEquals(focused, 7)
    }

    @Test func testWithoutAMonitorThereAWindowOfAColumnTakesTheEdge() async {
        addColumn(at: 0)
        await press(.move(.left))
        assertEquals(left.rootTilingContainer.layoutDescription, .h_tiles([.window(7), .v_tiles([.window(6)]), .window(1), .window(2)]))
    }

    /// Of windows 6 and 7, which has the focus
    private func addColumn(at index: Int) {
        let column = TilingContainer.newVTiles(parent: left.rootTilingContainer, adaptiveWeight: 1, index: index)
        for id in 6 ... 7 { _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: column).focusWindow() }
    }

    /// Beside the column that is in sight: the strip stays where it is
    @Test func testAMoveComesInBesideTheLastUsedColumn() async {
        right.rootTilingContainer.layout = .scrolling
        TestWindow.new(id: 8, parent: right.rootTilingContainer)
        Window.get(byId: 3)?.markAsMostRecentChild()
        await press(.move(.right))
        assertEquals(right.rootTilingContainer.layoutDescription, .h_scrolling([.window(3), .window(2), .window(4), .window(8)]))
    }

    /// The next window of the app opens where the user is, not where one of them was pushed to
    @Test func testAMoveInADirectionMakesNoRule() async {
        SettingsStore.shared.update { $0.windowRules = [] }
        defer { SettingsStore.shared.update { $0.windowRules = [] } }
        await press(.move(.right))
        assertEquals(Window.get(byId: 2)?.nodeWorkspace, right)
        assertEquals(SettingsStore.shared.settings.windowRules, [])
        await press(.moveWindowToMonitor(.next, follows: true))
        assertEquals(SettingsStore.shared.settings.windowRules.map(\.actions), [[.moveWindowToWorkspace("left")]])
    }

    /// Nothing is above: the focus stays, the window takes the edge
    @Test func testWithoutAMonitorThereTheEdgeIsTheEnd() async {
        await press(.focus(.up))
        assertEquals(focused, 2)
        await press(.move(.up))
        assertEquals(left.rootTilingContainer.layoutDescription, .v_tiles([.window(2), .h_tiles([.window(1)])]))
    }

    /// Its columns stay its root container
    @Test func testTheEdgeOfAScrollingWorkspaceIsTheEnd() async {
        left.rootTilingContainer.layout = .scrolling
        await press(.move(.up))
        assertEquals(left.rootTilingContainer.layoutDescription, .h_scrolling([.window(1), .window(2)]))
    }
}

@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// The columns of a scrolling workspace move under a mouse that rests, and the focus follows the mouse: only the mouse enters a window, no window the
/// mouse, and hovering doesn't move the columns. The screen is 1920x1080, no gaps
@MainActor
@Suite(.serializedGlobally)
struct ColumnsAndTheMouseTest {
    private let workspace: Workspace
    private let start = ContinuousClock.now

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "here")
        workspace.rootTilingContainer.layout = .scrolling
        mouseTracker = FocusFollowsMouseTracker()
    }

    private var offset: CGFloat { workspace.rootTilingContainer.scrollOffset }

    /// The first one has the focus, and the workspace is laid out
    private func columns(_ shares: CGFloat...) async throws -> [TestWindow] {
        let root = workspace.rootTilingContainer
        let windows = shares.enumerated().map { TestWindow.new(id: OpaqueWindowId(UInt64($0.offset + 1)), parent: root, adaptiveWeight: $0.element * 2) }
        try await focusWithTheKeyboard(windows[0])
        assertEquals(move(to: 5), .leave) // Another workspace is shown: what the mouse is over there isn't entered
        return windows
    }

    private func focusWithTheKeyboard(_ window: TestWindow) async throws {
        try await runLightSession(.hotkeyBinding, .forceRun) {
            #expect(window.focusWindow())
            window.nativeFocus()
        }
    }

    /// A mouse event, with the hit test of the real one
    private func move(to x: CGFloat, _ y: CGFloat = 500) -> FocusFollowsMouseTracker.MouseMove {
        mouseTracker.mouseMoved(
            to: CGPoint(x: x, y: y), focused: globalFocus.windowOrNil, focusChanges: focusChangesByOtherMeans, now: start,
            windowsAt: { $0.monitorApproximation.visibleWorkspace.windowsThatTheMouseMayFocus($0) }, frontmost: { _ in nil },
            desktop: { CGPoint(x: x, y: y).monitorApproximation.desktop },
        )
    }

    /// The mouse goes into the window, which gets the focus
    private func hover(_ window: TestWindow) async throws {
        let x = max(0, try #require(window.axRectForTest).minX) + 10
        assertEquals(move(to: x), .enter)
        assertEquals(mouseTracker.checked(real: window, focused: globalFocus.windowOrNil, focusChanges: focusChangesByOtherMeans, now: start), window)
        try await runLightSession(.focusFollowsMouse, .forceRun) { focusFollowsMouse(to: window, ifNothingChangedSince: .now) }
        assertEquals(globalFocus.windowOrNil, window)
    }

    /// A complete session of something that has nothing to do with it, e.g. a new title in another app
    private func anotherApp() async throws { try await heavySteps(.layout, missed: MissedChanges.notCollected) { _ in } }

    /// The session that finds that the windows are closed: after it looked at the focus
    private func theAppsClose(_ windows: [TestWindow]) async throws {
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in
            TestApp.shared.focusedWindow = nil // Until macOS focuses the next one
            for window in windows { window.unbindAsClosed() }
        }
    }

    // MARK: No window enters the mouse

    @Test func testTheColumnsMoveUnderTheMouse() async throws {
        let windows = try await columns(0.5, 0.5, 0.5)
        _ = move(to: 100)
        try await focusWithTheKeyboard(windows[2])
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 101, y: 500)), [windows[1]])
        assertEquals(move(to: 101), .leave)
        assertEquals(move(to: 102), .stay)
        assertEquals(move(to: 1000), .leave) // Has the focus
        assertEquals(move(to: 900), .enter) // Now it's the mouse
    }

    /// The offset stays, and there is another window under the mouse all the same
    @Test func testAColumnGetsLonger() async throws {
        let windows = try await columns(1.0 / 3, 0.5, 0.5)
        _ = move(to: 1700)
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1700, y: 500)), [windows[2]])
        let offset = offset
        _ = try await runLightSession(.hotkeyBinding, .forceRun) { await parseCommand("resize width 1/2").cmdOrDie.run(.defaultEnv, .emptyStdin) }
        assertEquals(self.offset, offset)
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1701, y: 500)), [windows[1]])
        assertEquals(move(to: 1701), .leave)
    }

    /// The columns moved, and before the next event the mouse went on into another one
    @Test func testTheMouseEntersAColumnInTheSameEvent() async throws {
        let windows = try await columns(0.5, 0.5, 0.5, 0.5)
        _ = move(to: 100)
        try await focusWithTheKeyboard(windows[2]) // 2 and 3 are on the screen
        try await focusWithTheKeyboard(windows[1])
        assertEquals(move(to: 1000), .enter)
        assertEquals(mouseTracker.checked(real: windows[2], focused: windows[1], focusChanges: focusChangesByOtherMeans, now: start), windows[2])
    }

    @Test func testASlide() async throws {
        config.animatesScrolling = true
        let windows = try await columns(0.5, 0.5, 0.5)
        _ = move(to: 100)
        try await focusWithTheKeyboard(windows[2])
        for x in stride(from: 101 as CGFloat, to: 130, by: 1) {
            #expect([.leave, .stay].contains(move(to: x)))
            try await Task.sleep(for: .milliseconds(10))
        }
        while windows[2].axRectForTest?.minX != 960 { try await Task.sleep(for: .milliseconds(10)) }
        #expect([.leave, .stay].contains(move(to: 131)))
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 131, y: 500)), [windows[1]])
    }

    /// A window that is closed, on any workspace: the next one takes its place
    @Test func testTheWindowUnderTheMouseIsClosed() async throws {
        workspace.rootTilingContainer.layout = .tiles
        let windows = try await columns(0.5, 0.5, 0.5)
        _ = move(to: 1000)
        windows[1].unbindAsClosed()
        try await anotherApp()
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1001, y: 500)), [windows[2]])
        assertEquals(move(to: 1001), .leave)
        assertEquals(move(to: 100), .leave)
        assertEquals(move(to: 1001), .enter)
    }

    // MARK: Hovering doesn't move the columns

    /// The second one is cut at the edge of the screen
    @Test(arguments: [false, true]) func testAColumnThatIsHoveredStaysWhereItIs(centers: Bool) async throws {
        config.centersFocusedColumn = centers
        let windows = try await columns(0.6, 0.5, 0.5)
        assertEquals(offset, 0)
        try await hover(windows[1])
        try await anotherApp()
        assertEquals(offset, 0)
        try await runLightSession(.menuBarButton, .forceRun, readOnly: true) {} // `list-windows` of a status bar
        try await anotherApp()
        assertEquals(offset, 0)
        try await runLightSession(.hotkeyBinding, .forceRun) {} // Any shortcut
        assertEquals(offset, centers ? 672 : 192)
    }

    /// A click in the hovered column, and at once an app says something: one session for both, which has the event of the app
    @Test func testAClickShowsTheColumn() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        try await hover(windows[1])
        mouseLocationForTest = CGPoint(x: 1300, y: 500)
        try await GlobalObserver.leftMouseButtonWasReleased(.forceRun)
        assertEquals(completeRefreshSessionsAskedForInTests.last?.description, RefreshSessionEvent.globalObserverLeftMouseUp.description)
        try await anotherApp()
        assertEquals(offset, 192)
    }

    /// The hovered column and the one before it are closed at once. The next one in line gets the focus, which isn't the mouse's doing: the same session
    /// shows it whole
    @Test func testTheHoveredColumnIsClosed() async throws {
        let windows = try await columns(0.5, 0.5, 0.5, 0.4, 0.5)
        try await focusWithTheKeyboard(windows[4])
        try await focusWithTheKeyboard(windows[0])
        try await hover(windows[1])
        try await theAppsClose(Array(windows[...1]))
        assertEquals(globalFocus.windowOrNil, windows[4])
        assertEquals(windows[4].axRectForTest?.maxX, 1920)
    }

    /// The focus falls to a column that was hovered before the closed one: that isn't the mouse's doing either. The same session shows it whole, no later one
    @Test func testTheFocusFallsToAColumnThatWasHoveredBefore() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        try await focusWithTheKeyboard(windows[1])
        assertEquals(offset, 192) // The first one is cut
        _ = move(to: 1900)
        try await hover(windows[0])
        try await hover(windows[1])
        assertEquals(offset, 192)
        try await theAppsClose([windows[1]])
        assertEquals(globalFocus.windowOrNil, windows[0])
        assertEquals(offset, 0)
        try await anotherApp()
        assertEquals(offset, 0)
    }

    /// On its way the mouse also goes over a floating window: the column that it was in before stays where it is
    @Test func testAFloatingWindowIsHoveredAfterTheColumn() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        let floating = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 1500, topLeftY: 100, width: 300, height: 200))
        try await hover(windows[1])
        try await runLightSession(.focusFollowsMouse, .forceRun) { focusFollowsMouse(to: floating, ifNothingChangedSince: .now) }
        assertEquals(globalFocus.windowOrNil, floating)
        try await anotherApp()
        assertEquals(offset, 0)
    }

    /// The mouse went over the column to a floating window, and that one is closed: the focus falls back to the column, which isn't the mouse's doing. The
    /// same session shows it whole, no later one
    @Test func testTheFloatingWindowThatWasHoveredAfterTheColumnIsClosed() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        let floating = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 1500, topLeftY: 100, width: 300, height: 200))
        try await hover(windows[1])
        try await runLightSession(.focusFollowsMouse, .forceRun) { focusFollowsMouse(to: floating, ifNothingChangedSince: .now) }
        try await anotherApp()
        assertEquals(offset, 0)
        try await theAppsClose([floating])
        assertEquals(globalFocus.windowOrNil, windows[1])
        assertEquals(offset, 192)
        try await anotherApp()
        assertEquals(offset, 192)
    }

    /// The column before the hovered one is closed: with the same offset it would be off the screen
    @Test func testTheHoveredColumnStaysOnTheScreen() async throws {
        let windows = try await columns(0.5, 0.5, 0.5, 0.5, 0.5, 0.5)
        try await focusWithTheKeyboard(windows[2])
        _ = move(to: 1000) // The second one came to the mouse: it has to leave it first
        try await hover(windows[1])
        assertEquals(offset, 960)
        windows[0].unbindAsClosed()
        try await anotherApp()
        assertEquals(globalFocus.windowOrNil, windows[1])
        assertEquals(windows[1].axRectForTest?.minX, 0)
    }

    /// The mouse goes on to the other monitor: the column that it hovered on the way stays where it is
    @Test func testTheMouseGoesOnToAnotherMonitor() async throws {
        let below = windowOnTheMonitorBelow()
        let windows = try await columns(0.6, 0.5, 0.5)
        try await hover(windows[1])
        try await hoverBelow(below)
        try await anotherApp()
        assertEquals(offset, 0)
    }

    /// The mouse is on the other monitor, and the column that is shown here is closed: the next one in line is shown whole, nobody hovered that one
    @Test func testAColumnIsClosedWhileTheMouseIsOnAnotherMonitor() async throws {
        let below = windowOnTheMonitorBelow()
        let windows = try await columns(0.5, 0.5, 0.4, 0.5)
        try await focusWithTheKeyboard(windows[3])
        try await focusWithTheKeyboard(windows[0])
        try await hoverBelow(below)
        windows[0].unbindAsClosed()
        try await anotherApp()
        assertEquals(globalFocus.windowOrNil, below)
        assertEquals(windows[3].axRectForTest?.maxX, 1920)
    }

    private func windowOnTheMonitorBelow() -> TestWindow {
        setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), Rect(topLeftX: 0, topLeftY: 1080, width: 1920, height: 1080)])
        gcMonitors()
        let other = Workspace.get(byName: "other")
        #expect(globalSortedMonitorInfos[1].takeWorkspace(other))
        return TestWindow.new(id: 9, parent: other.rootTilingContainer)
    }

    private func hoverBelow(_ window: TestWindow) async throws {
        assertEquals(move(to: 1300, 1500), .enter)
        try await runLightSession(.focusFollowsMouse, .forceRun) { focusFollowsMouse(to: window, ifNothingChangedSince: .now) }
        assertEquals(globalFocus.windowOrNil, window)
    }

    /// The session of the mouse finds that macOS has moved the focus, and the mouse chose nothing
    @Test func testMacOsMovesTheFocusInASessionOfTheMouse() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        windows[1].landNativeFocusForTest()
        try await runLightSession(.focusFollowsMouse, .forceRun) {}
        assertEquals(globalFocus.windowOrNil, windows[1])
        try await anotherApp()
        assertEquals(offset, 192)
    }

    /// The user hovers a column, and goes away and back with cmd-tab: the second time it wasn't the mouse
    @Test func testMacOsFocusesTheHoveredColumnAgain() async throws {
        let windows = try await columns(0.6, 0.5, 0.5)
        try await hover(windows[1])
        for window in [windows[1], windows[0], windows[1]] { // MarSpace sees that the first one arrived
            window.landNativeFocusForTest()
            try await runLightSession(.focusFollowsMouse, .forceRun) {}
            assertEquals(globalFocus.windowOrNil, window)
        }
        try await anotherApp()
        assertEquals(offset, 192)
    }
}

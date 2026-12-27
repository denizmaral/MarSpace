@testable import AppBundle
import Common
import Testing

/// `close` asks the app, like a click on the close button. The app decides, and the session that finds the window gone changes the layout
@MainActor
@Suite(.serializedGlobally)
struct CloseCommandTest {
    init() {
        setUpWorkspacesForTests()
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
    }

    @discardableResult
    private func run(_ command: String) async throws -> CmdResult {
        let command = try #require(parseCommand(command).cmdOrNil)
        return try await runLightSession(.hotkeyBinding, .forceRun) { await command.run(.defaultEnv, .emptyStdin) }
    }

    /// The session that the answer of the app asks for
    private func nextSession(_ whatTheAppsTell: () -> Void = {}) async throws {
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in whatTheAppsTell() }
    }

    @Test(arguments: [("close", 1), ("close --window-id 2", 2)])
    func testTheWindowGoesWhenItsAppHasClosedIt(_ command: String, closed: Int) async throws {
        let root = Workspace.get(byName: name).rootTilingContainer
        let windows = [TestWindow.new(id: 1, parent: root), TestWindow.new(id: 2, parent: root)]
        #expect(windows[0].focusWindow())

        try await run(command)
        assertEquals(windows.map(\.closeRequestsForTest), closed == 1 ? [1, 0] : [0, 1])
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(globalFocus.windowOrNil, windows[0])

        let stays = windows[closed == 1 ? 1 : 0]
        try await nextSession { windows[closed - 1].closeForTest() }
        assertEquals(root.layoutDescription, .h_tiles([.window(stays.windowId)]))
        assertEquals(globalFocus.windowOrNil, stays)
    }

    /// "Do you want to save the changes?", and the user cancels. The window was a new one for MarSpace then: without its tile and its pin, and with the window rules
    @Test(arguments: ["close", "close --quit-if-last-window"], ["tile", "pinned", "popped out"])
    func testAWindowWhoseAppAsksBackKeepsItsPlace(_ command: String, _ kind: String) async throws {
        config.enableNormalizationFlattenContainers = true
        TestApp.shared.windowsCountForTest = 1
        defer { TestApp.shared.windowsCountForTest = nil }
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let column = TilingContainer.newVTiles(parent: workspace.rootTilingContainer, adaptiveWeight: 3)
        let window = TestWindow.new(id: 2, parent: column, adaptiveWeight: 5, rect: Rect(topLeftX: 100, topLeftY: 100, width: 500, height: 400))
        TestWindow.new(id: 3, parent: column)
        window.nativeFocus()
        #expect(window.focusWindow())
        switch kind {
            case "tile": break
            case "pinned": try await run("layout floating"); try await run("pin on")
            default: try await run("pop-out")
        }
        try await nextSession()
        #expect(window.isPinned == (kind == "pinned") && (window.poppedOut != nil) == (kind == "popped out"))
        let before = fingerprint(workspace), (isPinned, poppedOut) = (window.isPinned, window.poppedOut)

        try await run(command)
        try await nextSession()
        assertEquals(fingerprint(workspace), before)
        #expect(window.isPinned == isPinned && window.poppedOut == poppedOut)
        assertEquals(globalFocus.windowOrNil, window)
    }

    /// The app may not tell that a window was closed, and it isn't always the one in front: a session asks it
    @Test func testTheAppIsAskedForItsWindowsAfterItsAnswer() {
        let app = TestApp(pid: 77)
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer, app: app)
        window.askToClose()
        assertEquals(completeRefreshScopesAskedForInTests, [.apps([77])])
    }

    @Test func testQuitIfLastWindow() async throws {
        let app = TestApp(pid: 78), root = Workspace.get(byName: name).rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root, app: app)
        #expect(window.focusWindow())

        app.windowsCountForTest = 2
        try await run("close --quit-if-last-window")
        #expect((app.quitRequestsForTest, window.closeRequestsForTest) == (0, 1))

        app.windowsCountForTest = 1
        assertEquals(try await run("close --quit-if-last-window").exitCode.rawValue, 0)
        #expect((app.quitRequestsForTest, window.closeRequestsForTest) == (1, 1))
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))

        app.takesQuitRequestsForTest = false
        assertEquals(try await run("close --quit-if-last-window").exitCode.rawValue, 2)
    }

    @Test func testAllWindowsButTheCurrentOneAreAsked() async throws {
        let workspace = Workspace.get(byName: name)
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId(UInt64($0)), parent: workspace.rootTilingContainer) }
        let dialog = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        #expect(windows[1].focusWindow())
        try await run("close-all-windows-but-current")
        assertEquals((windows + [dialog]).map(\.closeRequestsForTest), [1, 0, 1, 1])
        try await nextSession { windows[0].closeForTest(); dialog.closeForTest() } // The third one asks back
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(3)]))
        assertEquals(globalFocus.windowOrNil, windows[1])
    }

    /// It isn't in the cache of closed windows then, which would put all windows back when its app shows it again. Behind the lock screen, the apps have no windows
    @Test(arguments: ["close", "close --quit-if-last-window"])
    func testAWindowThatWasClosedOnRequestIsToldFromOneThatIsAway(_ command: String) async throws {
        TestApp.shared.windowsCountForTest = 1
        defer { TestApp.shared.windowsCountForTest = nil }
        let root = Workspace.get(byName: name).rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root), other = TestWindow.new(id: 2, parent: root, app: TestApp(pid: 79))
        #expect(window.focusWindow())
        let epoch = WindowServerBlindness.shared.epoch
        let now = BlindPeriods.Snapshot(epoch: epoch, isBlind: false)
        #expect(!window.wentOnRequest(now))
        try await run(command)
        #expect(window.wentOnRequest(now))
        #expect(!other.wentOnRequest(now))
        let gone = [other, window].splitByCloseRequest { now }
        assertEquals(gone.onRequest, [window])
        assertEquals(gone.others, [other])
        assertEquals([other].splitByCloseRequest { Issue.record("Nobody asked for it"); return now }.others, [other])
        #expect(!window.wentOnRequest(BlindPeriods.Snapshot(epoch: epoch + 1, isBlind: true)))
        #expect(!window.wentOnRequest(BlindPeriods.Snapshot(epoch: epoch + 1, isBlind: false)))
    }
}

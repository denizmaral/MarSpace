@testable import AppBundle
import Common
import Foundation
import Testing

/// The test windows belong to one app (pid 0): another app is pid 1
@MainActor
@Suite(.serializedGlobally)
struct FocusAfterCloseTest {
    init() { setUpWorkspacesForTests() }

    private let testAppPid: pid_t = 0
    private let otherAppPid: pid_t = 1

    private func close(_ window: Window, of pid: pid_t) -> WindowThatLeft {
        WindowThatLeft(id: window.windowId, pid: pid, parent: window.unbindAsClosed().parent)
    }

    /// a: the last window, the window that closes. b: the window that macOS, or a command, gave the focus right before
    private func setUpTheSwitchToB(byMacOs: Bool = true) async -> (last: TestWindow, closing: TestWindow, focused: TestWindow) {
        let last = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let closing = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        let focused = TestWindow.new(id: 3, parent: Workspace.get(byName: "b").rootTilingContainer)
        assertEquals(last.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        await checkOnFocusChangedCallbacks_nonCancellable() // What a session does: the focused workspace is known
        if byMacOs { countFocusChangeByMacOs() } // Like `updateFocusCache`
        assertEquals(focused.focusWindow(), true) // The focus moved to b just now
        await checkOnFocusChangedCallbacks_nonCancellable()
        return (last, closing, focused)
    }

    /// The user or an app activated another app, and a window of the workspace that was left closed (a screen sharing app
    /// activated the browser and closed its window): the focus stays. MarSpace went back and activated Finder there
    @Test func testTheFocusStaysWhenAnotherAppWasActivatedAndTheAppOfTheClosedWindowRunsOn() async {
        let (_, closing, focused) = await setUpTheSwitchToB()
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: true, frontmost: activated(testAppPid, after: otherAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, nil) // Nothing activated
    }

    /// The app quit with its window, macOS activated the next app (on another workspace): back to the workspace of the
    /// closed window. AeroSpace issue #1089
    @Test func testTheFocusGoesBackWhenTheAppOfTheClosedWindowQuit() async {
        let (last, closing, focused) = await setUpTheSwitchToB()
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: false, frontmost: activated(testAppPid, after: otherAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, last)
        assertEquals(TestApp.shared.focusedWindow, last)
    }

    /// macOS focused the next window of the app, on another workspace: back to the workspace of the closed window, and macOS gets the window there too: it's of the same app, and the keys went on to the one on the other workspace, in its corner
    @Test func testTheFocusGoesBackWhenMacosFocusedTheNextWindowOfTheApp() async {
        let (last, closing, focused) = await setUpTheSwitchToB()
        focused.landNativeFocusForTest()
        moveFocusAfterItsWindowLeft(close(closing, of: testAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: testAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, last)
        assertEquals(TestApp.shared.focusedWindow, last)
    }

    @Test func testAWindowOfAWorkspaceLeftLongerAgoChangesNothing() async throws {
        let (_, closing, focused) = await setUpTheSwitchToB()
        let left = try #require(lastWorkspaceThatLostTheFocus)
        lastWorkspaceThatLostTheFocus = WorkspaceThatLostTheFocus(name: left.name, windowId: left.windowId, isByMacOs: true, at: .now - .seconds(2))
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: false, frontmost: activated(testAppPid, after: otherAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, focused)
    }

    /// The window asked back before it closed, and the user went on to another workspace with a command: they stay there
    @Test func testTheFocusStaysWhenTheUserWentToTheOtherWorkspace() async {
        let (_, closing, focused) = await setUpTheSwitchToB(byMacOs: false)
        focused.landNativeFocusForTest()
        moveFocusAfterItsWindowLeft(close(closing, of: testAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: testAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, focused)
    }

    /// macOS moved the focus to b for another reason: the window that closes hadn't the focus
    @Test func testTheFocusStaysWhenAWindowClosesThatDidntHaveIt() async {
        let (last, _, focused) = await setUpTheSwitchToB()
        focused.landNativeFocusForTest()
        moveFocusAfterItsWindowLeft(close(last, of: testAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: testAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, focused)
    }

    /// Another window of the same app closes, and a newer one was only bound: it's the last one of the workspace, but nobody focused it
    @Test func testAWindowThatClosesBehindTheFocusedOneChangesNothing() {
        let root = Workspace.get(byName: "a").rootTilingContainer
        let focused = TestWindow.new(id: 1, parent: root)
        assertEquals(focused.focusWindow(), true)
        focused.landNativeFocusForTest()
        let closing = TestWindow.new(id: 2, parent: root)
        TestWindow.new(id: 3, parent: root).markAsMostRecentChild() // Like a new window
        moveFocusAfterItsWindowLeft(close(closing, of: testAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: testAppPid), .window(focused))
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, focused)
    }

    /// The app is left active without a window: macOS gets the next window of the workspace. AeroSpace issue #65
    @Test func testAnAppLeftWithoutAWindowGivesTheFocusToTheNextWindowOfTheWorkspace() {
        let next = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let closing = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        assertEquals(next.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: otherAppPid), .noWindow)
        assertEquals(globalFocus.windowOrNil, next)
        assertEquals(TestApp.shared.focusedWindow, next)
    }

    /// The only floating window closes: its container is empty, and was the last one that had the focus. The tile that was used last gets it, also in a column
    @Test func testTheOnlyFloatingWindowGivesTheFocusToTheTileThatWasUsedLast() {
        let workspace = Workspace.get(byName: "a")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let column = TilingContainer.newVTiles(parent: workspace.rootTilingContainer, adaptiveWeight: 1)
        let last = TestWindow.new(id: 2, parent: column)
        TestWindow.new(id: 3, parent: column)
        let closing = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        assertEquals(last.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: true, frontmost: FrontmostHistory(pid: otherAppPid), .noWindow)
        assertEquals(globalFocus.windowOrNil, last)
        assertEquals(TestApp.shared.focusedWindow, last)
    }

    /// A window that opens then goes next to that tile, not to the end of the workspace
    @Test func testANewWindowAfterTheOnlyFloatingWindowOpensNextToTheTileThatWasUsedLast() {
        let workspace = Workspace.get(byName: "a")
        let last = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let closing = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        let new = TestWindow.new(id: 4, parent: Workspace.get(byName: "b").rootTilingContainer)
        assertEquals(last.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        _ = closing.unbindAsClosed()
        new.bindAsNewTilingWindow(to: workspace)
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(4), .window(2)]))
    }

    /// A window of the focused workspace closed while another app is frontmost (the user switched to it, the session
    /// hasn't seen it yet): MarSpace doesn't activate the next window of the workspace, it would take the focus from that app
    @Test func testAWindowThatClosesWhileAnotherAppIsFrontmostActivatesNothing() {
        let next = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let closing = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        assertEquals(next.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: true, frontmost: activated(2, after: otherAppPid), .noWindow)
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    /// The focus of MarSpace is on the next window from then on, not on the one that opens next without the focus (`open -g`)
    @Test func testAWindowThatOpensAfterwardsDoesntGetTheFocusOfTheOneThatClosedBehindAnotherApp() {
        let root = Workspace.get(byName: "a").rootTilingContainer
        let next = TestWindow.new(id: 1, parent: root)
        let closing = TestWindow.new(id: 2, parent: root)
        assertEquals(next.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: true, frontmost: activated(2, after: otherAppPid), .noWindow)
        TestWindow.new(id: 3, parent: root).markAsMostRecentChild() // Like a new window
        assertEquals(globalFocus.windowOrNil, next)
        assertEquals(TestApp.shared.focusedWindow, nil) // Nothing activated
    }

    /// An app that didn't have the focus quit (it was activated a while ago, then the user went to another app): the focus
    /// stays with the app that has it. MarSpace activated Finder on the workspace of the window of the app that quit
    @Test func testAnAppThatQuitInTheBackgroundActivatesNothing() {
        let next = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let closing = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        assertEquals(next.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: false, frontmost: activated(5, after: otherAppPid, secondsAgo: 7), .noWindow)
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    /// The frontmost app quit and macOS gave the focus to the next app: macOS gets the next window of the workspace
    @Test func testTheFrontmostAppThatQuitGivesTheFocusToTheNextWindowOfTheWorkspace() {
        let next = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let closing = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer)
        assertEquals(next.focusWindow(), true)
        assertEquals(closing.focusWindow(), true)
        moveFocusAfterItsWindowLeft(close(closing, of: otherAppPid), isAppRunning: false, frontmost: activated(5, after: otherAppPid), .noWindow)
        assertEquals(TestApp.shared.focusedWindow, next)
    }

    @Test func testTheHistoryRecordsWhichAppHadTheFocusBefore() {
        let start = ContinuousClock.now
        let history = FrontmostHistory(pid: 1).changed(to: 2, at: start)
        assertEquals(history, FrontmostHistory(pid: 2, previousPid: 1, changedAt: start))
        assertEquals(history.changed(to: 2, at: start + .seconds(5)), history) // No change
        assertEquals(history.passedTheFocusOn(1, within: .seconds(1), now: start + .milliseconds(500)), true)
        assertEquals(history.passedTheFocusOn(1, within: .seconds(1), now: start + .seconds(2)), false)
        assertEquals(history.passedTheFocusOn(2, within: .seconds(1), now: start), false)
    }

    /// `pid` got the focus from `previous`
    private func activated(_ pid: pid_t, after previous: pid_t, secondsAgo: Int64 = 0) -> FrontmostHistory {
        FrontmostHistory(pid: previous).changed(to: pid, at: .now - .seconds(secondsAgo))
    }

    @Test func testAProcessThatExistsIsAlive() {
        assertEquals(isProcessAlive(getpid()), true)
        assertEquals(isProcessAlive(pid_t(Int32.max)), false)
    }
}

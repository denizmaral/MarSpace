@testable import AppBundle
import AppKit
import Common
import Testing

/// Focus follows the mouse into the window that is really on top. The windows under the mouse come from the observed
/// frames (what the user sees: App Store and GitHub Desktop are bigger than their tiles and overlap). See
/// FocusFollowsMouseTracker
@MainActor
@Suite(.serializedGlobally)
struct FocusFollowsMouseTrackerTest {
    init() {
        setUpWorkspacesForTests()
        // The mouse is over the workspace that is shown: the windows of the others aren't focused
        check(Workspace.get(byName: name).focusWorkspace())
    }

    /// As the window server lists them, front to back: the menu bar over the window of the Dock, which is as large as the screen (seen on macOS 27.2)
    @Test func testAClickOnTheMenuBarTakesTheKeyboardFromNobody() {
        func windows(_ layers: Int...) -> [WindowOnTheScreen] { layers.map { WindowOnTheScreen(id: 1, pid: 1, layer: $0, bounds: .zero) } }
        #expect(windows(24, 20).isMenuBarInFront)
        #expect(!windows(101, 24, 20).isMenuBarInFront) // A menu that is open
        #expect(!windows(20, 0).isMenuBarInFront)
        #expect(!windows(0).isMenuBarInFront)
        #expect(!windows().isMenuBarInFront)
    }

    /// The search over all apps is open: the mouse moves over a window on the way to it, and what is typed still goes into the search
    @Test func testAPanelKeepsTheKeyboardWhileTheMouseMoves() {
        #expect(!focusMayFollowTheMouse(keyWindow: SearchPanelWindow()))
        #expect(focusMayFollowTheMouse(keyWindow: NSWindow()))
        #expect(focusMayFollowTheMouse(keyWindow: nil))
    }

    private let start = ContinuousClock.now

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }

    /// Mail fills the workspace, a small floating window (focused, e.g. its app was clicked in the Dock) is in front of it.
    /// The mouse crosses Mail on its way to the floating window: Mail isn't focused, it would hide the floating window
    @Test func testFocusedFloatingWindowKeepsTheFocusOverTheTilingWindowBehindIt() async throws {
        let workspace = Workspace.get(byName: name)
        let mail = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()
        let small = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        small.setAxFrame(CGPoint(x: 600, y: 300), CGSize(width: 400, height: 300))
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [], top: nil) // The Dock

        assertEquals(tracker.mouseMoved(over: [mail], focused: small, focusChanges: 0, now: at(0), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: mail, focused: small, focusChanges: 0, now: at(5)), nil) // Not focused
        assertEquals(tracker.mouseMoved(over: [mail], focused: small, focusChanges: 0, now: at(20), frontmost: { nil }), .stay)
        // Into the floating window (on top, focused), and back over Mail: still not focused, and no recheck loop
        assertEquals(tracker.mouseMoved(over: [mail, small], focused: small, focusChanges: 0, now: at(40), frontmost: { small }), .leave)
        assertEquals(tracker.mouseMoved(over: [mail], focused: small, focusChanges: 0, now: at(60), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: mail, focused: small, focusChanges: 0, now: at(65)), nil)
        assertEquals(tracker.mouseMoved(over: [mail], focused: small, focusChanges: 0, now: at(300), frontmost: { nil }), .stay)
    }

    @Test func testWhereTheMouseMayFocus() async throws {
        let workspace = Workspace.get(byName: name)
        let left = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let right = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()
        let overLeft = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        overLeft.setAxFrame(CGPoint(x: 100, y: 100), CGSize(width: 300, height: 300))
        let other = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        other.setAxFrame(CGPoint(x: 200, y: 200), CGSize(width: 300, height: 300))

        #expect(!FocusFollowsMouseTracker.mayFocus(left, from: overLeft)) // A focused floating window over the tiling window
        #expect(FocusFollowsMouseTracker.mayFocus(right, from: overLeft)) // It doesn't overlap the tiling window
        #expect(FocusFollowsMouseTracker.mayFocus(overLeft, from: left)) // Tiling to floating
        #expect(FocusFollowsMouseTracker.mayFocus(other, from: overLeft)) // Floating to floating
        #expect(FocusFollowsMouseTracker.mayFocus(right, from: left)) // Tiling to tiling
        #expect(FocusFollowsMouseTracker.mayFocus(left, from: nil)) // Nothing focused
    }

    /// The windows of a floating workspace overlap, and the window that gets the focus comes to the front: on its way to a
    /// window, the mouse would bring the windows that it crosses over it. The mouse is over no window there. When the
    /// workspace tiles again, the window under the resting mouse is taken as it is, the mouse that enters another one
    /// focuses it
    @Test func testTheFocusDoesntFollowTheMouseOnAFloatingWorkspace() async throws {
        let workspace = Workspace.get(byName: name)
        let back = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let front = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(front.focusWindow())
        mouseTracker = FocusFollowsMouseTracker()
        await parseCommand("workspace-layout floating").cmdOrDie.run(.defaultEnv, .emptyStdin)
        Workspace.applyFloatingLayouts()
        try await workspace.layoutWorkspace()

        let mouse = CGPoint(x: 600, y: 540) // Over both floating windows, over the left tile when the workspace tiles
        assertEquals(workspace.windowsUnderMouse(mouse).map(\.windowId), [1, 2])
        assertEquals(workspace.windowsThatTheMouseMayFocus(mouse), [])
        assertEquals(moved(over: workspace.windowsThatTheMouseMayFocus(mouse), focused: front, at: 0), .leave) // The switch
        // Across the windows
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1200, y: 540)).map(\.windowId), [1, 2])
        assertEquals(moved(over: workspace.windowsThatTheMouseMayFocus(CGPoint(x: 1200, y: 540)), focused: front, at: 50), .stay)
        // The session of a check that chose a window before the workspace floated
        focusFollowsMouse(to: back, ifNothingChangedSince: .now)
        assertEquals(globalFocus.windowOrNil, front)

        await parseCommand("workspace-layout tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        Workspace.applyFloatingLayouts()
        try await workspace.layoutWorkspace()
        assertEquals(workspace.windowsThatTheMouseMayFocus(mouse), [back])
        assertEquals(moved(over: [back], focused: front, at: 100), .leave)
        assertEquals(moved(over: [back], focused: front, at: 600), .stay)
        assertEquals(moved(over: [front], focused: front, at: 700), .leave)
        assertEquals(moved(over: [back], focused: front, at: 800), .enter)
        assertEquals(mouseTracker.checked(real: back, focused: front, focusChanges: focusChangesByOtherMeans, now: at(805)), back)
    }

    /// A check chose the left window, then a shortcut switched the layout before the session of the check ran. The
    /// shortcut keeps the focus where it is: the window under the resting mouse isn't focused (its column would scroll the
    /// screen to it)
    @Test func testAWindowChosenBeforeALayoutSwitchIsntFocused() async throws {
        let workspace = Workspace.get(byName: name)
        let left = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let right = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(right.focusWindow())
        let checkpoint = FocusFollowsMouseCheckpoint.now // The check found the left window under the mouse

        await parseCommand("workspace-layout scrolling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        try await workspace.layoutWorkspace()
        focusFollowsMouse(to: left, ifNothingChangedSince: checkpoint)
        assertEquals(globalFocus.windowOrNil, right)

        focusFollowsMouse(to: left, ifNothingChangedSince: .now) // A check after the switch
        assertEquals(globalFocus.windowOrNil, left)
    }

    /// GitHub Desktop (left, focused) covers a strip of App Store. The mouse moves over the strip into App Store
    @Test func testFocusFollowsAcrossTheRealBorderOfAWiderNeighbor() {
        let (gitHub, appStore, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [gitHub], top: gitHub)

        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: gitHub, focusChanges: 0, now: at(0), frontmost: { gitHub }), .leave) // GitHub Desktop on top
        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: gitHub, focusChanges: 0, now: at(10), frontmost: { gitHub }), .stay)
        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 0, now: at(20), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: appStore, focused: gitHub, focusChanges: 0, now: at(25)), appStore)
        assertEquals(tracker.mouseMoved(over: [appStore], focused: appStore, focusChanges: 0, now: at(1000), frontmost: { nil }), .stay)

        // And back: App Store (focused now) covers the strip
        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: appStore, focusChanges: 0, now: at(1010), frontmost: { appStore }), .leave)
        assertEquals(tracker.mouseMoved(over: [gitHub], focused: appStore, focusChanges: 0, now: at(1020), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: gitHub, focused: appStore, focusChanges: 0, now: at(1025)), gitHub)
    }

    /// The keyboard focuses GitHub Desktop while the mouse is over App Store: GitHub Desktop covers the strip now. The
    /// mouse moves over the strip and back into App Store
    @Test func testKeyboardFocusedNeighborCoversAPartOfTheWindowUnderTheMouse() {
        let (gitHub, appStore, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 0, now: at(0), frontmost: { nil }), .stay)
        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: gitHub, focusChanges: 0, now: at(10), frontmost: { gitHub }), .leave)
        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 0, now: at(20), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: appStore, focused: gitHub, focusChanges: 0, now: at(25)), appStore)
    }

    /// The keyboard focused another window. Moving inside the window under the mouse doesn't take the focus back
    @Test func testSmallMovesDontStealTheFocusChangedByOtherMeans() {
        let (_, appStore, terminal) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        for time in stride(from: 0, through: 1000, by: 50) {
            assertEquals(tracker.mouseMoved(over: [appStore], focused: terminal, focusChanges: 0, now: at(time), frontmost: { nil }), .stay)
        }
    }

    /// App Store is on top of the strip where GitHub Desktop is behind it. Passing over the border of GitHub Desktop is not
    /// entering another window
    @Test func testPassingOverTheBorderOfAWindowBehindDoesntStealTheFocus() {
        let (gitHub, appStore, terminal) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: terminal, focusChanges: 0, now: at(0), frontmost: { appStore }), .leave)
        assertEquals(tracker.mouseMoved(over: [appStore], focused: terminal, focusChanges: 0, now: at(10), frontmost: { nil }), .leave) // No accessibility call
        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: terminal, focusChanges: 0, now: at(20), frontmost: { appStore }), .leave)
    }

    /// Where GitHub Desktop is on top, the mouse is over another window than before
    @Test func testEnteringTheStripWhereTheNeighborIsOnTop() {
        let (gitHub, appStore, terminal) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: terminal, focusChanges: 0, now: at(0), frontmost: { gitHub }), .enter)
        assertEquals(tracker.checked(real: gitHub, focused: terminal, focusChanges: 0, now: at(5)), gitHub)
    }

    @Test func testMenuOverTheWindow() {
        let (first, second, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [first], top: first)

        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(0), frontmost: { nil }), .enter)
        assertNil(tracker.checked(real: nil, focused: first, focusChanges: 0, now: at(5)))
        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(50), frontmost: { nil }), .stay)
        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(200), frontmost: { nil }), .recheck)
        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(210), frontmost: { nil }), .stay) // The recheck is running
        assertNil(tracker.checked(real: nil, focused: first, focusChanges: 0, now: at(215)))
        // The menu is closed
        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(400), frontmost: { nil }), .recheck)
        assertEquals(tracker.checked(real: second, focused: first, focusChanges: 0, now: at(405)), second)
        assertEquals(tracker.mouseMoved(over: [second], focused: second, focusChanges: 0, now: at(1000), frontmost: { nil }), .stay)
    }

    /// A floating window behind the focused tiling window: its visible part is another window
    @Test func testFloatingWindowBehindTheFocusedTilingWindow() {
        let workspace = Workspace.get(byName: name)
        let (tiling, _, _) = windows()
        let floating = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [tiling], top: tiling)

        assertEquals(tracker.mouseMoved(over: [floating, tiling], focused: tiling, focusChanges: 0, now: at(0), frontmost: { tiling }), .leave)
        assertEquals(tracker.mouseMoved(over: [floating], focused: tiling, focusChanges: 0, now: at(10), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: floating, focused: tiling, focusChanges: 0, now: at(15)), floating)
    }

    @Test func testGapAndReenteringTheWindow() {
        let (first, second, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [first], top: first)

        assertEquals(tracker.mouseMoved(over: [], focused: second, focusChanges: 0, now: at(0), frontmost: { nil }), .leave)
        assertEquals(tracker.mouseMoved(over: [second], focused: second, focusChanges: 0, now: at(10), frontmost: { nil }), .leave)
        // The keyboard focused the other window meanwhile. The mouse left the window and enters it again
        assertEquals(tracker.mouseMoved(over: [], focused: first, focusChanges: 0, now: at(20), frontmost: { nil }), .leave)
        assertEquals(tracker.mouseMoved(over: [second], focused: first, focusChanges: 0, now: at(30), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: second, focused: first, focusChanges: 0, now: at(35)), second)
    }

    /// E.g. after Mission Control, the window under the mouse is not focused until the mouse enters another window
    @Test func testWindowUnderTheMouseAtTheStartIsNotFocused() {
        let (first, second, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [first], top: first)

        assertEquals(tracker.mouseMoved(over: [first], focused: second, focusChanges: 0, now: at(0), frontmost: { nil }), .stay)
        assertEquals(tracker.mouseMoved(over: [first, second], focused: second, focusChanges: 0, now: at(10), frontmost: { second }), .leave)
    }

    /// The first accessibility call to App Store after a restart was slow: the keyboard focused GitHub Desktop before the
    /// check of the window under the mouse was done. The later action wins
    @Test func testCheckDoesntFocusAfterTheFocusWasChangedByOtherMeans() {
        let (gitHub, appStore, _) = windows()
        var tracker = FocusFollowsMouseTracker()

        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 7, now: at(0), frontmost: { nil }), .enter)
        // The keyboard: App Store, then GitHub Desktop again
        assertNil(tracker.checked(real: appStore, focused: gitHub, focusChanges: 9, now: at(600)))
        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 9, now: at(700), frontmost: { nil }), .stay)
        // Over the strip that GitHub Desktop covers, and back into App Store
        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: gitHub, focusChanges: 9, now: at(800), frontmost: { gitHub }), .leave)
        assertEquals(tracker.mouseMoved(over: [appStore], focused: gitHub, focusChanges: 9, now: at(900), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: appStore, focused: gitHub, focusChanges: 9, now: at(905)), appStore)
    }

    @Test func testOnlyFocusChangesByOtherMeansAreCounted() async {
        let (first, second, _) = windows()
        _ = first.focusWindow()
        await checkOnFocusChangedCallbacks_nonCancellable()
        let before = focusChangesByOtherMeans

        _ = second.focusWindow()
        await $refreshSessionEvent.withValue(.focusFollowsMouse) { await checkOnFocusChangedCallbacks_nonCancellable() }
        assertEquals(focusChangesByOtherMeans, before)

        _ = first.focusWindow()
        await $refreshSessionEvent.withValue(.hotkeyBinding) { await checkOnFocusChangedCallbacks_nonCancellable() }
        assertEquals(focusChangesByOtherMeans, before + 1)
    }

    /// Mail is launched while the mouse crosses Terminal. The check focuses Terminal, but when its session starts, macOS has
    /// focused the window of Mail, which its window rule moved to workspace M: Mail keeps the focus
    @Test func testAnAppThatTakesTheFocusWinsOverAnEarlierCheck() {
        let terminal = TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        let mail = TestWindow.new(id: 2, parent: Workspace.get(byName: "M").rootTilingContainer)
        _ = terminal.focusWindow()
        updateFocusCache(terminal)
        let checkpoint = FocusFollowsMouseCheckpoint.now // The check found Terminal under the mouse

        updateFocusCache(mail) // The session takes over the macOS focus
        focusFollowsMouse(to: terminal, ifNothingChangedSince: checkpoint)
        assertEquals(globalFocus.windowOrNil, mail)
        assertEquals(globalFocus.workspace.name, "M")
    }

    /// The focus that focus-follows-mouse gave arrives in macOS later: not a change by other means
    @Test func testItsOwnFocusInMacOsIsntAChangeByOtherMeans() {
        let (first, second, _) = windows()
        _ = first.focusWindow()
        updateFocusCache(first)
        let checkpoint = FocusFollowsMouseCheckpoint.now

        focusFollowsMouse(to: second, ifNothingChangedSince: checkpoint)
        updateFocusCache(second)
        assertEquals(globalFocus.windowOrNil, second)
        assertEquals(focusChangesByOtherMeans, checkpoint.focusChanges)
    }

    /// The mouse moves fast: focus-follows-mouse focuses the first window while the second one is checked
    @Test func testOwnFocusChangeDoesntCancelTheNextCheck() {
        let (first, second, third) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [third], top: third)

        assertEquals(tracker.mouseMoved(over: [first], focused: third, focusChanges: 3, now: at(0), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: first, focused: third, focusChanges: 3, now: at(5)), first)
        assertEquals(tracker.mouseMoved(over: [second], focused: third, focusChanges: 3, now: at(10), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: second, focused: first, focusChanges: 3, now: at(15)), second)
    }

    /// A window that floats above the focused one without being focused (always on top, a panel): which one is on top is
    /// checked
    @Test func testFloatingWindowAboveTheFocusedWindow() {
        let workspace = Workspace.get(byName: name)
        let (focused, _, _) = windows()
        let panel = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [focused], top: focused)

        assertEquals(tracker.mouseMoved(over: [panel, focused], focused: focused, focusChanges: 0, now: at(0), frontmost: { panel }), .enter)
        assertEquals(tracker.checked(real: panel, focused: focused, focusChanges: 0, now: at(5)), panel)
        // Clicked into the panel, then out of it
        assertEquals(tracker.mouseMoved(over: [focused], focused: panel, focusChanges: 1, now: at(100), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: focused, focused: panel, focusChanges: 1, now: at(105)), focused)
    }

    /// An accordion is one place on the screen, its most recent window: the others only peek out by the accordion padding
    @Test func testAccordionIsItsMostRecentWindow() async throws {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        let (first, second, third) = windows()
        second.markAsMostRecentChild()
        try await workspace.layoutWorkspace()

        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 5, y: 500)), [second]) // The padding of the first window
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 960, y: 500)), [second])
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1915, y: 500)), [second]) // The padding of the last window
        _ = (first, third)
    }

    /// Fast switching: App Store was just focused by the mouse and is on top of the strip in the window server, but the focus
    /// of AeroSpace is still (or again) GitHub Desktop for a moment. The window on top comes from the window server, not
    /// from the focus: moving on into GitHub Desktop focuses it
    @Test func testFocusThatLagsBehindTheStackingDoesntHideTheWindowOnTop() {
        let (gitHub, appStore, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        assertEquals(tracker.mouseMoved(over: [gitHub, appStore], focused: gitHub, focusChanges: 0, now: at(0), frontmost: { appStore }), .leave)
        assertEquals(tracker.mouseMoved(over: [gitHub], focused: appStore, focusChanges: 0, now: at(10), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: gitHub, focused: appStore, focusChanges: 0, now: at(15)), gitHub)
    }

    /// Leaving App Store (focused, on top) into GitHub Desktop: the first mouse position is in the resize margin that macOS
    /// hit tests around App Store, the check finds App Store. Checked again on the next moves: GitHub Desktop is focused
    @Test func testCheckThatFindsAWindowNextToTheMouseIsRepeated() {
        let (gitHub, appStore, _) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [appStore], top: appStore)

        assertEquals(tracker.mouseMoved(over: [gitHub], focused: appStore, focusChanges: 0, now: at(0), frontmost: { nil }), .enter)
        assertNil(tracker.checked(real: appStore, focused: appStore, focusChanges: 0, now: at(5)))
        assertEquals(tracker.mouseMoved(over: [gitHub], focused: appStore, focusChanges: 0, now: at(50), frontmost: { nil }), .stay)
        assertEquals(tracker.mouseMoved(over: [gitHub], focused: appStore, focusChanges: 0, now: at(120), frontmost: { nil }), .recheck)
        assertEquals(tracker.checked(real: gitHub, focused: appStore, focusChanges: 0, now: at(125)), gitHub)
        assertEquals(tracker.mouseMoved(over: [gitHub], focused: gitHub, focusChanges: 0, now: at(1000), frontmost: { nil }), .stay)
    }

    /// The keyboard shows another workspace while the mouse rests: other windows are under the mouse without it crossing a
    /// window border. The first move doesn't focus the window under it, only entering another window does
    @Test func testWindowsUnderTheRestingMouseChangedByAWorkspaceSwitch() {
        let (first, second, third) = windows()
        var tracker = FocusFollowsMouseTracker(windowsUnderMouse: [first], top: first)

        tracker.takeTheNextWindowsAsTheyAre()
        assertEquals(tracker.mouseMoved(over: [second], focused: third, focusChanges: 1, now: at(0), frontmost: { nil }), .leave)
        assertEquals(tracker.mouseMoved(over: [second], focused: third, focusChanges: 1, now: at(500), frontmost: { nil }), .stay)
        assertEquals(tracker.mouseMoved(over: [third], focused: third, focusChanges: 1, now: at(600), frontmost: { nil }), .leave)
        assertEquals(tracker.mouseMoved(over: [second], focused: third, focusChanges: 1, now: at(700), frontmost: { nil }), .enter)
        assertEquals(tracker.checked(real: second, focused: third, focusChanges: 1, now: at(705)), second)
    }

    /// A swipe with four fingers to an app in macOS fullscreen and back, or its app quits. For MarSpace the window in fullscreen belongs to the workspace
    /// that it was opened on: this one or another. The mouse was moved over it, on the way back it's over another window than the one that macOS focuses
    /// again: the first move focuses it (the owner, 2026-11-20). During the visit the windows of the desktop aren't there, and they come back after the focus:
    /// a move in between finds none
    @Test(arguments: [name, "fullscreen"], [false, true])
    func testTheMouseComesBackFromAFullscreenSpaceOverAnotherWindow(itsWorkspace: String, didItsAppQuit: Bool) async throws {
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        let root = Workspace.get(byName: name).rootTilingContainer
        let (left, right) = (TestWindow.new(id: 1, parent: root), TestWindow.new(id: 2, parent: root))
        let fullscreen = TestWindow.new(id: 3, parent: Workspace.get(byName: itsWorkspace).rootTilingContainer, app: TestApp(pid: 7))
        fullscreen.isMacosFullscreenForTest = true
        try await macOsFocusesInASession(right)
        mouseTracker = FocusFollowsMouseTracker()
        _ = moved(to: 1500, at: 0)

        try await macOsFocusesInASession(fullscreen) { for window in [left, right] { window.lifeStatus = .onHiddenSpace } }
        #expect(fullscreen.parent is MacosFullscreenWindowsContainer)
        assertEquals(globalFocus.windowOrNil, fullscreen)
        for x in [1400, 700, 100] as [CGFloat] { #expect([.leave, .stay].contains(moved(to: x, at: 100))) }

        try await macOsFocusesInASession(right) {
            assertEquals(globalFocus.windowOrNil, right)
            assertEquals(moved(to: 101, at: 200), .stay) // The windows aren't back yet
            for window in [left, right] { window.lifeStatus = .alive }
            if didItsAppQuit { fullscreen.unbindAsClosed() }
        }
        assertEquals(moved(to: 102, at: 300), .enter)
        assertEquals(mouseTracker.checked(real: left, focused: right, focusChanges: focusChangesByOtherMeans, now: at(305)), left)
        assertEquals(moved(to: 103, at: 400), .stay)
    }

    enum Visit: CaseIterable {
        /// A dialog of the window in fullscreen has the focus, and the mouse is over it when the visit ends
        case ofADialog
        /// MarSpace knows no window there, e.g. a video in fullscreen. The focus stays what it was
        case ofAnUnknownWindow
    }

    /// The focus isn't with a window in macOS fullscreen while its Space is shown, and the mouse wins all the same: on the workspace that was left, and on
    /// another one, whose window was chosen in the Dock or with cmd-tab
    @Test(arguments: Visit.allCases, [name, "other"])
    func testTheMouseComesBackFromASpaceWithoutAFocusedFullscreenWindow(_ visit: Visit, to workspace: String) async throws {
        let desktop = setUpTheDesktop()
        try await macOsFocusesInASession(desktop.right)
        _ = moved(to: 1500, at: 0)

        let dialog = try await self.visit(visit, desktop)
        for x in [1400, 700, 100] as [CGFloat] { #expect([.leave, .stay].contains(moved(to: x, at: 100))) }

        let (left, right) = workspace == name ? (desktop.left, desktop.right) : (desktop.otherLeft, desktop.otherRight)
        try await macOsFocusesInASession(right) {
            _ = moved(to: 101, at: 200) // The windows aren't back yet
            for window in desktop.all { window.lifeStatus = .alive }
            dialog?.lifeStatus = .onHiddenSpace
        }
        assertEquals(globalFocus.windowOrNil, right)
        assertEquals(moved(to: 102, at: 300), .enter)
        assertEquals(mouseTracker.checked(real: left, focused: right, focusChanges: focusChangesByOtherMeans, now: at(305)), left)
    }

    /// The apps tell one after the other: a window of a workspace that isn't shown is back, so the desktop is, and those of the shown one come later
    @Test func testTheWindowsUnderTheMouseComeBackAfterThoseOfAnotherWorkspace() async throws {
        let desktop = setUpTheDesktop()
        try await macOsFocusesInASession(desktop.right)
        _ = moved(to: 1500, at: 0)
        _ = try await visitTheFullscreenWindow(desktop)
        _ = moved(to: 100, at: 100)

        try await macOsFocusesInASession(desktop.right) { desktop.otherLeft.lifeStatus = .alive }
        assertEquals(mainMonitorInfo.desktop, .shown)
        assertEquals(moved(to: 101, at: 200), .stay)
        try await session { for window in desktop.all { window.lifeStatus = .alive } }
        assertEquals(moved(to: 103, at: 300), .enter)
    }

    /// The windows aren't there while the screen is locked either, and the mouse moves before they are back: nobody was on another Space
    @Test func testTheMouseMovesWhileTheScreenIsLocked() async throws {
        let desktop = setUpTheDesktop()
        try await macOsFocusesInASession(desktop.right)
        _ = moved(to: 1500, at: 0)

        allAppsWereAsked(isScreenLocked: true)
        TestApp.shared.focusedWindow = nil
        try await session { for window in desktop.all { window.lifeStatus = .onHiddenSpace } }
        assertEquals(moved(to: 100, at: 100), .leave)
        try await macOsFocusesInASession(desktop.right) { for window in desktop.all { window.lifeStatus = .alive } }
        allAppsWereAsked(isScreenLocked: false)

        assertEquals(moved(to: 101, at: 200), .leave)
        assertEquals(moved(to: 102, at: 700), .stay)
    }

    /// A shortcut leaves the window in fullscreen, and the mouse moves before the windows of the desktop are back: the keyboard chose the window
    @Test func testTheMouseMovesWhileAShortcutLeavesTheFullscreenSpace() async throws {
        let desktop = setUpTheDesktop()
        try await macOsFocusesInASession(desktop.right)
        _ = moved(to: 1500, at: 0)
        _ = try await visitTheFullscreenWindow(desktop)
        _ = moved(to: 100, at: 100)

        try await runLightSession(.hotkeyBinding, .forceRun) {
            #expect(desktop.right.focusWindow())
            desktop.right.nativeFocus()
        }
        assertEquals(moved(to: 101, at: 200), .stay)
        assertEquals(moved(to: 102, at: 210), .stay)
        try await session { for window in desktop.all { window.lifeStatus = .alive } }
        assertEquals(moved(to: 103, at: 300), .leave)
        assertEquals(moved(to: 104, at: 800), .stay)
        assertEquals(moved(to: 1500, at: 900), .leave)
        assertEquals(moved(to: 104, at: 1000), .enter)
    }

    /// The user keeps every tile on another Space, and only floating windows are here. That lasts, and the mouse goes from one to the other: a shortcut
    /// that showed the workspace takes the first one as it is, and cmd-tab to another workspace does too
    @Test func testTheMouseBetweenFloatingWindowsWhileEveryTileIsOnAnotherSpace() async throws {
        let desktop = setUpTheDesktop()
        func floating(_ id: OpaqueWindowId, on workspace: String, x: CGFloat) -> TestWindow {
            TestWindow.new(id: id, parent: Workspace.get(byName: workspace).floatingWindowsContainer, rect: Rect(topLeftX: x, topLeftY: 100, width: 300, height: 800))
        }
        let (a, b) = (floating(7, on: name, x: 50), floating(8, on: name, x: 1000))
        let (otherA, otherB) = (floating(9, on: "other", x: 50), floating(10, on: "other", x: 1000))
        try await macOsFocusesInASession(b) { for window in desktop.all { window.lifeStatus = .onHiddenSpace } }
        assertEquals(mainMonitorInfo.desktop, .withoutItsWindows)

        resetFocusFollowsMouse(because: "a shortcut")
        assertEquals(moved(to: 100, at: 0), .leave)
        assertEquals(moved(to: 700, at: 100), .leave) // Between them
        #expect(a.focusWindow())
        assertEquals(moved(to: 1100, at: 200), .enter)
        assertEquals(mouseTracker.checked(real: b, focused: a, focusChanges: focusChangesByOtherMeans, now: at(205)), b)

        try await macOsFocusesInASession(otherA)
        assertEquals(globalFocus.windowOrNil, otherA)
        assertEquals(moved(to: 1101, at: 300), .leave) // The window that cmd-tab chose keeps the focus
        assertEquals(moved(to: 1102, at: 800), .stay)
        assertEquals(moved(to: 100, at: 900), .leave)
        assertEquals(moved(to: 1100, at: 1000), .enter)
        assertEquals(mouseTracker.checked(real: otherB, focused: otherA, focusChanges: focusChangesByOtherMeans, now: at(1005)), otherB)
    }

    /// Two tiles on the workspace of the test, and two on another one
    private struct TwoWorkspaces {
        let left, right, otherLeft, otherRight: TestWindow
        var all: [TestWindow] { [left, right, otherLeft, otherRight] }
    }

    private func setUpTheDesktop() -> TwoWorkspaces {
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        mouseTracker = FocusFollowsMouseTracker()
        let (root, other) = (Workspace.get(byName: name).rootTilingContainer, Workspace.get(byName: "other").rootTilingContainer)
        return TwoWorkspaces(
            left: TestWindow.new(id: 1, parent: root), right: TestWindow.new(id: 2, parent: root),
            otherLeft: TestWindow.new(id: 5, parent: other), otherRight: TestWindow.new(id: 6, parent: other),
        )
    }

    /// - Returns: the dialog
    private func visit(_ visit: Visit, _ desktop: TwoWorkspaces) async throws -> TestWindow? {
        switch visit {
            case .ofADialog:
                let fullscreen = try await visitTheFullscreenWindow(desktop)
                let place = Rect(topLeftX: 50, topLeftY: 100, width: 300, height: 800)
                let dialog = TestWindow.new(id: 4, parent: Workspace.get(byName: "fullscreen").floatingWindowsContainer, rect: place)
                dialog.dialogLink = DialogLink(of: dialog.windowId, isModal: true, mainWindow: dialog.windowId, lastFocused: fullscreen.windowId)
                try await macOsFocusesInASession(dialog)
                assertEquals(globalFocus.windowOrNil, dialog)
                return dialog
            case .ofAnUnknownWindow:
                TestApp.shared.focusedWindow = nil
                try await session { for window in desktop.all { window.lifeStatus = .onHiddenSpace } }
                assertEquals(globalFocus.windowOrNil, desktop.right)
                return nil
        }
    }

    private func visitTheFullscreenWindow(_ desktop: TwoWorkspaces) async throws -> TestWindow {
        let fullscreen = TestWindow.new(id: 3, parent: Workspace.get(byName: "fullscreen").rootTilingContainer)
        fullscreen.isMacosFullscreenForTest = true
        try await macOsFocusesInASession(fullscreen) { for window in desktop.all { window.lifeStatus = .onHiddenSpace } }
        #expect(fullscreen.parent is MacosFullscreenWindowsContainer)
        return fullscreen
    }

    private func macOsFocusesInASession(_ window: TestWindow, _ whatTheAppsTell: () -> Void = {}) async throws {
        window.landNativeFocusForTest()
        try await session(whatTheAppsTell)
    }

    private func session(_ whatTheAppsTell: () -> Void) async throws {
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in whatTheAppsTell() }
    }

    /// The mouse rested over the right window, the keyboard focused the left one. A visit of the fullscreen Space without
    /// touching the mouse changes nothing: moving it over the right window afterwards doesn't take the focus
    @Test func testTheMouseRestsDuringAVisitOfAFullscreenSpace() async {
        let (left, right, fullscreen) = await setUpTheMouseOverTheRightWindow()
        await macOsFocuses(left)
        await macOsFocuses(fullscreen)
        await macOsFocuses(left)

        assertEquals(moved(over: [right], focused: left, at: 0), .leave)
        assertEquals(moved(over: [right], focused: left, at: 500), .stay)
    }

    /// A workspace shortcut leaves the window in fullscreen, the mouse was moved over it meanwhile. The keyboard chose the
    /// window, not macOS: the one under the mouse is taken as it is, like after any workspace switch with the keyboard
    @Test func testAShortcutLeavesTheFullscreenSpace() async {
        let (left, right, fullscreen) = await setUpTheMouseOverTheRightWindow()
        await macOsFocuses(fullscreen)
        assertEquals(moved(over: [], focused: fullscreen, at: 0), .leave)
        await commandFocuses(right)

        assertEquals(moved(over: [left], focused: right, at: 100), .leave)
        assertEquals(moved(over: [left], focused: right, at: 600), .stay)
    }

    /// The keyboard shows another workspace and comes back, no window in fullscreen: as before, the window under the
    /// resting mouse is taken as it is
    @Test func testAWorkspaceSwitchAndBackTakesTheWindowsAsTheyAre() async {
        let (left, right, _) = await setUpTheMouseOverTheRightWindow()
        let other = TestWindow.new(id: 4, parent: Workspace.get(byName: "other").rootTilingContainer)
        await macOsFocuses(other)
        assertEquals(moved(over: [], focused: other, at: 0), .leave)
        await macOsFocuses(right)

        assertEquals(moved(over: [left], focused: right, at: 100), .leave)
        assertEquals(moved(over: [left], focused: right, at: 600), .stay)
    }

    /// Two tiles on the workspace of the test with the mouse over the focused right one, and a window in macOS fullscreen
    /// that belongs to another workspace
    private func setUpTheMouseOverTheRightWindow() async -> (left: TestWindow, right: TestWindow, fullscreen: TestWindow) {
        let workspace = Workspace.get(byName: name)
        let left = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let right = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let fullscreen = TestWindow.new(id: 3, parent: Workspace.get(byName: "fullscreen").macOsNativeFullscreenWindowsContainer)
        await macOsFocuses(right)
        mouseTracker = FocusFollowsMouseTracker(windowsUnderMouse: [right], top: right)
        return (left, right, fullscreen)
    }

    /// What a refresh session makes of the window that macOS focused
    private func macOsFocuses(_ window: TestWindow) async {
        updateFocusCache(nil) // Whatever the test before left as the focus of macOS
        updateFocusCache(window)
        assertEquals(globalFocus.windowOrNil, window)
        await checkOnFocusChangedCallbacks_nonCancellable()
    }

    /// What the session of a command makes of the window that the command focused (e.g. a workspace shortcut)
    private func commandFocuses(_ window: TestWindow) async {
        assertEquals(window.focusWindow(), true)
        await checkOnFocusChangedCallbacks_nonCancellable()
    }

    private func moved(over windows: [Window], focused: Window, at milliseconds: Int) -> FocusFollowsMouseTracker.MouseMove {
        mouseTracker.mouseMoved(
            over: windows, before: { nil }, focused: focused, focusChanges: focusChangesByOtherMeans, now: at(milliseconds), frontmost: { _ in nil },
            desktop: { mainMonitorInfo.desktop },
        )
    }

    /// Like the event of the mouse, with the windows that are there now
    private func moved(to x: CGFloat, at milliseconds: Int) -> FocusFollowsMouseTracker.MouseMove {
        mouseTracker.mouseMoved(
            to: CGPoint(x: x, y: 500), focused: globalFocus.windowOrNil, focusChanges: focusChangesByOtherMeans, now: at(milliseconds),
            windowsAt: { globalFocus.workspace.windowsThatTheMouseMayFocus($0) }, frontmost: { _ in nil }, desktop: { mainMonitorInfo.desktop },
        )
    }

    /// The hit test sees what the user sees, not the tiles: App Store (left) is 1000 wide in its 960 wide tile
    @Test func testWindowsUnderTheMouseAreFoundByTheirObservedFrames() async throws {
        let workspace = Workspace.get(byName: name)
        let appStore = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        appStore.minimumSizeForTest = CGSize(width: 1000, height: 0)
        let gitHub = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()

        let y = 500.0
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 500, y: y)), [appStore])
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 980, y: y)), [appStore, gitHub]) // The tile of GitHub Desktop
        assertEquals(workspace.windowsUnderMouse(CGPoint(x: 1500, y: y)), [gitHub])
    }

    private func windows() -> (TestWindow, TestWindow, TestWindow) {
        let workspace = Workspace.get(byName: name)
        return (
            TestWindow.new(id: 1, parent: workspace.rootTilingContainer),
            TestWindow.new(id: 2, parent: workspace.rootTilingContainer),
            TestWindow.new(id: 3, parent: workspace.rootTilingContainer),
        )
    }
}

extension FocusFollowsMouseTracker {
    /// Where the windows didn't move since the previous event, only the mouse did, and the desktop is shown
    mutating func mouseMoved(over windows: [Window], focused: Window?, focusChanges: UInt, now: ContinuousClock.Instant, frontmost: () -> Window?) -> MouseMove {
        mouseMoved(over: windows, before: { nil }, focused: focused, focusChanges: focusChanges, now: now, frontmost: { _ in frontmost() }, desktop: { .shown })
    }
}

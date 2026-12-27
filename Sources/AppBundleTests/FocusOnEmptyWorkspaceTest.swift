@testable import AppBundle
import AppKit
import Common
import Testing

/// `appForTests` is the app that macOS has in front, nil is MarSpace itself. `landNativeFocusForTest` is what macOS does, `nativeFocus` what
/// MarSpace asks it for
@MainActor
@Suite(.serializedGlobally)
struct FocusOnEmptyWorkspaceTest {
    private let terminal: TestWindow
    private let chat: TestWindow

    init() {
        setUpWorkspacesForTests()
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: 800, height: 600)
        terminal = TestWindow.new(id: 1, parent: Workspace.get(byName: "t").rootTilingContainer, rect: rect)
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        chat = TestWindow.new(id: 2, parent: Workspace.get(byName: "a").rootTilingContainer, rect: rect, app: TestApp(pid: 7))
    }

    private var workspace: String { globalFocus.workspace.name }

    /// That of a shortcut
    private func press(_ workspace: String) async throws {
        _ = try await runLightSession(.hotkeyBinding, .forceRun) { Workspace.get(byName: workspace).focusWorkspace() }
    }

    /// It follows when macOS brings another app to the front
    private func heavySession(_ scope: RefreshScope = .everything, _ whatTheAppsTell: () -> Void = {}) async throws {
        try await heavySteps(scope, missed: MissedChanges.notCollected) { _ in whatTheAppsTell() }
    }

    /// In the Dock, or with cmd-tab. macOS brings its app to the front, unless it's there already
    private func choose(_ window: TestWindow) async throws {
        if !isInFront(window.app) { window.landNativeFocusForTest() }
        try await heavySession()
    }

    /// The user is on the workspace of Terminal, and "a" is empty
    private func beAtTerminal() async throws {
        chat.unbindAsClosed()
        terminal.landNativeFocusForTest()
        try await heavySession()
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// macOS had activated Terminal when ChatGPT quit, MarSpace went back to the workspace of ChatGPT, and a click on Terminal in the Dock
    /// changed nothing: the user looked at the desktop
    @Test func testTheAppThatMacosActivatedWhenAnotherOneQuitIsFollowedWhenTheUserChoosesIt() async throws {
        chat.landNativeFocusForTest()
        try await heavySession()
        assertEquals(workspace, "a")

        terminal.landNativeFocusForTest() // ChatGPT quits: macOS activates the next app
        try await heavySession {
            let left = WindowThatLeft(id: chat.windowId, pid: chat.app.pid, parent: chat.unbindAsClosed().parent)
            moveFocusAfterItsWindowLeft(
                left, isAppRunning: false, frontmost: FrontmostHistory(pid: chat.app.pid).changed(to: terminal.app.pid, at: .now), .window(terminal),
            )
        }
        assertEquals(workspace, "a")
        assertEquals(globalFocus.windowOrNil, nil)
        #expect(appForTests == nil)
        try await heavySession()

        try await choose(terminal)
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// What is typed on an empty workspace went to the window that the user had left
    @Test func testAnEmptyWorkspaceTakesTheKeyboardFromTheWindowThatTheUserLeft() async throws {
        try await beAtTerminal()
        try await press("a")
        #expect(appForTests == nil)
        try await heavySession()
        assertEquals(workspace, "a")

        try await choose(terminal)
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// To Terminal and back at once: macOS brings Terminal to the front when the user has left it again
    @Test func testAnAppThatComesToTheFrontTooLateDoesntTakeTheUserAlong() async throws {
        try await beAtTerminal()
        try await press("a")
        try await heavySession()
        terminal.nativeFocusForTest = .told
        try await press("t")
        try await press("a")
        #expect(appForTests == nil)

        terminal.landNativeFocusForTest()
        try await heavySession()
        assertEquals(workspace, "a")
        #expect(appForTests == nil)
        try await heavySession()

        try await choose(terminal) // This time it's the user
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// The app that MarSpace asked for was there before the user left it: what comes next is their choice, however fast they are
    @Test func testAnAppIsFollowedRightAfterMarSpaceAskedForIt() async throws {
        try await beAtTerminal()
        try await press("a")
        try await heavySession()
        try await press("t")
        try await heavySession()
        try await press("a")
        try await heavySession()
        assertEquals(workspace, "a")

        try await choose(terminal)
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// Its app takes its time to raise the window, and the user has gone on: macOS never hears of it, and what comes next is their choice
    @Test func testAnAppIsFollowedRightAfterItsRequestWasWithdrawn() async throws {
        try await beAtTerminal()
        try await press("a")
        try await heavySession()
        terminal.nativeFocusForTest = .raising
        try await press("t")
        try await press("a")

        try await choose(terminal)
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// The sessions that follow a shortcut come faster than a slow app answers: asked again, it would start over each time
    @Test(arguments: [TestWindow.NativeFocusForTest.told, .raising])
    func testAWindowIsAskedForOnce(_ progress: TestWindow.NativeFocusForTest) async throws {
        try await beAtTerminal()
        try await press("a")
        try await heavySession()
        terminal.nativeFocusForTest = progress
        let before = terminal.nativeFocusRequestsForTest
        try await press("t")
        try await heavySession()
        try await heavySession()
        assertEquals(terminal.nativeFocusRequestsForTest - before, 1)

        terminal.landNativeFocusForTest()
        try await heavySession()
        assertEquals(globalFocus.windowOrNil, terminal)
        #expect(appForTests === terminal.app)
    }

    /// The upper limit is for what never ends by itself: macOS refused, or the app was in front already
    @Test func testARequestWithoutAnAnswerSaysNothingLater() {
        let now = ContinuousClock.now
        var focus = MacosFocus()
        focus.macosIsTold(of: 1, of: 7, now: now)
        assertEquals(focus.isUnderWay(1, now: now + .milliseconds(200)), true)
        assertEquals(focus.isUnderWay(1, now: now + .seconds(5)), false)
        assertEquals(focus.handover(to: 7, now: now + .seconds(5)), nil)

        focus.macosIsTold(of: 1, of: 7, now: now)
        assertEquals(focus.handover(to: 7, now: now + .milliseconds(200)), .milliseconds(200))
        assertEquals(focus.handover(to: 7, now: now + .milliseconds(300)), nil) // Once

        focus.ask(for: 1, of: 7, now: now)
        assertEquals(focus.isUnderWay(1, now: now), true)
        focus.ask(for: 2, of: 8, now: now) // The last one wins
        assertEquals(focus.isUnderWay(1, now: now), false)
        assertEquals(focus.handover(to: 8, now: now), nil) // macOS didn't know it yet

        focus.macosIsTold(of: 1, of: 7, now: now)
        focus.ask(for: 3, of: 7, now: now)
        focus.withdraw()
        assertEquals(focus.handover(to: 7, now: now), .zero) // macOS does the first one all the same
    }

    /// Its app doesn't come to the front (`open -g`). The keys went nowhere until a click
    @Test func testAWindowThatOpensOnTheEmptyWorkspaceGetsTheKeyboard() async throws {
        try await beAtTerminal()
        try await press("a")
        #expect(appForTests == nil)
        let app = TestApp(pid: 9)
        try await heavySession { TestWindow.new(id: 3, parent: Workspace.get(byName: "a").rootTilingContainer, app: app) }
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
        #expect(appForTests === app)
    }

    /// The user chose another app while the session ran
    @Test func testTheKeyboardIsntTakenFromAnAppThatTheUserChoseMeanwhile() async throws {
        try await beAtTerminal()
        try await press("a")
        terminal.landNativeFocusForTest()
        let other = TestApp(pid: 9)
        _ = Workspace.get(byName: "a").focusWorkspace()
        appForTests = other
        giveMacosTheFocus(isFocusOfMarSpace: false, .window(terminal))
        #expect(appForTests === other)
    }

    /// The window can still be seen, but the focus isn't there. Also in macOS fullscreen: that Space is on the other monitor
    @Test(arguments: [false, true])
    func testAnEmptyMonitorTakesTheKeyboardFromTheWindowOfTheOtherMonitor(isFullscreen: Bool) async throws {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1080)])
        gcMonitors()
        #expect(try #require(globalSortedMonitorInfos.last).takeWorkspace(Workspace.get(byName: "a")))
        if isFullscreen { try goFullscreen(terminal) }
        try await beAtTerminal()
        try await press("a")
        #expect(try #require(terminal.nodeWorkspace).isVisible)
        #expect(appForTests == nil)
        try await heavySession()

        try await choose(terminal)
        assertEquals(globalFocus.windowOrNil, terminal)
    }

    /// Its Space is still the one that the monitor shows
    @Test func testAWindowInMacosFullscreenKeepsTheKeyboardOfItsMonitor() async throws {
        try goFullscreen(terminal)
        try await beAtTerminal()
        try await press("a")
        assertEquals(workspace, "a")
        #expect(appForTests === terminal.app)
    }

    /// Over the window, on its Space
    @Test func testADialogOfAWindowInMacosFullscreenKeepsTheKeyboardOfItsMonitor() async throws {
        try goFullscreen(terminal)
        try await beAtTerminal()
        let dialog = TestWindow.new(id: 3, parent: Workspace.get(byName: "t").floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 3, isModal: false, mainWindow: terminal.windowId, lastFocused: nil)
        dialog.landNativeFocusForTest()
        try await heavySession()
        assertEquals(globalFocus.windowOrNil, dialog)
        try await press("a")
        assertEquals(workspace, "a")
        #expect(appForTests === dialog.app)
    }

    private func goFullscreen(_ window: TestWindow) throws {
        window.isMacosFullscreenForTest = true
        window.bind(to: try #require(window.nodeWorkspace).macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    /// Its last window was closed: ⌘N is still for it
    @Test func testAnAppWithoutAWindowKeepsTheKeyboard() async throws {
        chat.landNativeFocusForTest()
        try await heavySession()
        TestApp.shared.focusedWindow = nil
        appForTests = TestApp.shared
        try await heavySession { chat.unbindAsClosed() }
        assertEquals(globalFocus.windowOrNil, nil)
        #expect(appForTests === TestApp.shared)
    }

    /// A session that only lays out doesn't know who has the keyboard. It said that macOS had refused, and the time that macOS has for it began again
    @Test func testASessionThatOnlyLaysOutDoesntEndTheTakeover() async throws {
        try await beAtTerminal()
        try await press("a")
        try await heavySession(.layout)
        #expect(macosFocus.endTakeover() != nil)

        try await choose(terminal)
        try await press("a")
        try await heavySession() // MarSpace is in front
        assertEquals(macosFocus.endTakeover(), nil)
    }

    /// Once, so that it can be found in the log, and not from every session
    @Test func testARefusalOfMacosIsToldOnce() {
        var focus = MacosFocus()
        let start = ContinuousClock.now
        assertEquals(focus.takeOver(from: 1, now: start), .asked)
        assertEquals(focus.takeOver(from: 1, now: start + .milliseconds(300)), .askedAgain)
        assertEquals(focus.takeOver(from: 1, now: start + .seconds(2)), .refused)
        assertEquals(focus.takeOver(from: 1, now: start + .seconds(3)), .askedAgain)
        assertEquals(focus.takeOver(from: 2, now: start + .seconds(3)), .asked)
        focus.endTakeover()
        assertEquals(focus.takeOver(from: 2, now: start + .seconds(9)), .asked)
    }

    /// ⌘Q on an empty workspace would quit MarSpace. The keys of its window are for it, also when it's in the Dock: ⌘Q is its menu then
    @Test(arguments: [(false, false, false), (true, false, true), (false, true, true), (true, true, true)])
    func testNoKeyReachesTheMenuOfMarSpaceWithoutAWindow(hasKeyWindow: Bool, isWindowOpen: Bool, _ isForMarSpace: Bool) throws {
        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: "q",
            charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12,
        ))
        let marSpace = MarSpaceInFront(isInFront: true, hasKeyWindow: hasKeyWindow, isWindowOpen: isWindowOpen)
        assertEquals(keyForMarSpace(key, marSpace) != nil, isForMarSpace)
    }
}

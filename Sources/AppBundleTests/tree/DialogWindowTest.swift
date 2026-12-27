@testable import AppBundle
import AppKit
import Common
import Testing

/// A dialog opens on the workspace of the window that it belongs to, the user goes there (or it waits there), and the two
/// stay together (see DialogWindow.swift). The app shows an alert while the user is on another workspace: it came to the
/// user, and a window that was moved left its dialog behind
@MainActor
@Suite(.serializedGlobally)
struct DialogWindowTest {
    init() { setUpWorkspacesForTests() }

    private var a: Workspace { Workspace.get(byName: "a") }
    private var b: Workspace { Workspace.get(byName: "b") }

    private func facts(_ dump: String) throws -> NewWindowFacts {
        let dump = try AxDump(projectRoot.appending(path: "axDumps/\(dump).json5"))
        return dump.window.newWindowFacts(axApp: dump.app, dump.appBundleId, dump.activationPolicy, dump.windowLevel)
    }

    private func dialog(_ id: OpaqueWindowId, of window: OpaqueWindowId, modal: Bool, on workspace: Workspace) -> TestWindow {
        let dialog = TestWindow.new(id: id, parent: workspace.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: id, isModal: modal, mainWindow: window, lastFocused: nil)
        return dialog
    }

    private func windows(_ workspace: Workspace) -> Set<OpaqueWindowId> { Set(workspace.allLeafWindowsRecursive.map(\.windowId)) }

    private func move(_ window: Window, to workspace: String) async {
        let command = "move-node-to-workspace --window-id \(window.windowId.description) \(workspace)"
        await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    // MARK: What the app tells

    @Test(arguments: [
        ("ghostty_check_for_updates_2_alert", true, 2854), // An alert
        ("xcode_settings", false, 28187),
        ("finder_quick_look", false, 15986),
        ("telegram_image_viewer", false, 4232),
        ("transmission_torrent_inspector", false, 3007),
        ("intellij_native_open_window", true, 18690), // The open panel is the main window itself
        ("calculator", false, 14642), // It stands alone, and it's the main window itself
    ] as [(String, Bool, UInt32)])
    func testFactsOfRecordedDialogs(_ dump: String, _ isModal: Bool, _ mainWindow: UInt32) throws {
        let facts = try facts(dump)
        assertEquals(facts.type, .dialog)
        assertEquals(facts.dialog, DialogFacts(isModal: isModal, mainWindow: mainWindow))
    }

    @Test func testOtherWindowsAreNotAsked() throws {
        let facts = try facts("finder")
        assertEquals(facts.type, .window)
        assertEquals(facts.dialog, nil)
    }

    /// From what the app tells to the workspace: the window of the dialog is on another workspace than the user
    @Test(arguments: [
        ("ghostty_check_for_updates_2_alert", "a"), // Window 1 is the main window
        ("xcode_settings", "a"),
        ("intellij_native_open_window", "c"), // It's the main window itself: window 2 had the focus before
        ("calculator", "b"), // It stands alone: where the user is
    ])
    func testRecordedDialogOpensOnTheWorkspaceOfItsWindow(_ dump: String, _ workspace: String) throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        TestWindow.new(id: 2, parent: Workspace.get(byName: "c").rootTilingContainer)
        let own = try AxDump(projectRoot.appending(path: "axDumps/\(dump).json5")).window.containingNativeWindowId()
        let link = try facts(dump).dialog?.link(of: 3, lastFocused: 2) { $0 == own ? 3 : 1 }
        assertEquals(workspaceOfNewWindow(previous: nil, link: link) { b }.name, workspace)
    }

    // MARK: The window that it belongs to

    @Test func testDialogBelongsToTheMainWindowOfTheApp() {
        assertEquals(DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: 3)?.window, 1)
    }

    @Test func testModalDialogThatIsTheMainWindowBelongsToTheWindowThatHadTheFocus() {
        assertEquals(DialogLink(of: 2, isModal: true, mainWindow: 2, lastFocused: 1)?.window, 1)
        assertEquals(DialogLink(of: 2, isModal: true, mainWindow: 2, lastFocused: 2), nil)
        assertEquals(DialogLink(of: 2, isModal: true, mainWindow: nil, lastFocused: nil), nil)
    }

    /// Calculator, or the mini window of 1Password that a hotkey opens
    @Test func testWindowThatStandsAloneBelongsToNone() {
        assertEquals(DialogLink(of: 2, isModal: false, mainWindow: 2, lastFocused: 1), nil)
    }

    @Test func testAnAlertOfADialogBelongsToItsWindow() {
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = dialog(2, of: 1, modal: false, on: a)
        assertEquals(dialog(3, of: 2, modal: true, on: a).dialogWindow, window)
    }

    @Test func testACircleOfDialogsEnds() {
        let first = dialog(1, of: 2, modal: true, on: a)
        let second = dialog(2, of: 1, modal: true, on: a)
        assertEquals(first.dialogWindow, second)
        assertEquals(second.dialogWindow, first)
    }

    /// The startup session registers the windows in any order
    @Test func testTheWindowIsRegisteredAfterItsDialog() {
        let dialog = dialog(2, of: 1, modal: true, on: a)
        assertEquals(dialog.dialogWindow, nil)
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        assertEquals(dialog.dialogWindow, window)
        window.lifeStatus = .dead
        assertEquals(dialog.dialogWindow, nil)
    }

    // MARK: Where it opens

    @Test func testDialogOpensOnTheWorkspaceOfItsWindow() {
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let link = DialogLink(of: 2, isModal: true, mainWindow: 1, lastFocused: nil)
        assertEquals(workspaceOfNewWindow(previous: nil, link: link) { b }, a)
        assertEquals(workspaceOfNewWindow(previous: nil, link: nil) { b }, b)
        assertEquals(workspaceOfNewWindow(previous: "c", link: link) { b }.name, "c") // MarSpace was restarted
        window.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        assertEquals(workspaceOfNewWindow(previous: nil, link: link) { b }, b)
    }

    /// The app was busy, or it hadn't finished the dialog: it was taken for a popup, and floated where the user was, without its window
    @Test func testAPopupThatTurnsOutToBeADialogGoesToItsWindow() async {
        #expect(b.focusWorkspace())
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let popup = TestWindow.new(id: 2, parent: macosPopupWindowsContainer)
        await popup.placeAsNewWindow(RecognizedWindow(type: .dialog, dialogLink: DialogLink(of: 2, isModal: true, mainWindow: 1, lastFocused: nil)))
        #expect(popup.parent === a.floatingWindowsContainer)
        assertEquals(popup.dialogWindow, window)
        assertEquals(globalFocus.windowOrNil, popup) // The user goes there, as for one that opened just now
    }

    /// Without an answer, the window isn't tiled or left alone by what is missing. In the previous run it had its place, whatever it is
    @Test func testAWindowWithoutAnAnswerIsAPopupForNow() {
        assertEquals(typeOfNewWindow(nil, wasFloating: nil), .popup)
        assertEquals(typeOfNewWindow(nil, wasFloating: true), .dialog)
        assertEquals(typeOfNewWindow(nil, wasFloating: false), .window)
        assertEquals(typeOfNewWindow(RecognizedWindow(type: .popup, dialogLink: nil), wasFloating: false), .popup) // What the app says counts
        assertEquals(typeOfNewWindow(RecognizedWindow(type: .dialog, dialogLink: nil), wasFloating: false), .dialog)
    }

    /// Registers a dialog (or a window, without a link) like MacWindow does, the user is on workspace b
    private func register(_ id: OpaqueWindowId, dialogOf window: OpaqueWindowId? = nil, previous: String? = nil) -> TestWindow {
        let link = window.flatMap { DialogLink(of: id, isModal: true, mainWindow: $0, lastFocused: nil) }
        let workspace = workspaceOfNewWindow(previous: previous, link: link) { b }
        let registered = TestWindow.new(id: id, parent: link == nil ? workspace.rootTilingContainer : workspace.floatingWindowsContainer)
        registered.registerDialogLink(link, isPlaceKnown: previous != nil)
        return registered
    }

    /// MarSpace was restarted: window 1 is known from before, an alert opened meanwhile, and an alert of that one
    @Test(arguments: [[1, 2, 3], [1, 3, 2], [2, 1, 3], [2, 3, 1], [3, 1, 2], [3, 2, 1]] as [[OpaqueWindowId]])
    func testTheOrderOfTheRegistrationDoesntMatter(_ order: [OpaqueWindowId]) {
        for id in order {
            switch id {
                case 1: _ = register(1, previous: "a")
                case 2: _ = register(2, dialogOf: 1)
                default: _ = register(3, dialogOf: 2)
            }
        }
        assertEquals(windows(a), [1, 2, 3])
        assertEquals(windows(b), [])
    }

    @Test func testADialogThatHasAPlaceDoesntWaitForItsWindow() async {
        _ = register(2, dialogOf: 1, previous: "c")
        let moved = register(3, dialogOf: 1)
        await move(moved, to: "d") // By the user
        _ = register(1, previous: "a")
        assertEquals(windows(a), [1])
        assertEquals(windows(Workspace.get(byName: "c")), [2])
        assertEquals(windows(Workspace.get(byName: "d")), [3])
    }

    /// The rule of the app runs on the dialog before its window is there
    @Test func testADialogThatARuleMovedStillComesToItsWindow() async {
        config.onWindowDetected = [WindowDetectedCallback(run: parseCommand("move-node-to-workspace c").cmdOrDie)]
        let alert = register(2, dialogOf: 1)
        await runOnWindowDetected(ifConventional: alert)
        assertEquals(windows(Workspace.get(byName: "c")), [2])
        _ = register(1, previous: "a")
        assertEquals(windows(a), [1, 2])
    }

    // MARK: The user goes to it

    /// A new dialog that has its place, after the window rules, like MacWindow does
    private func open(_ id: OpaqueWindowId, dialogOf window: OpaqueWindowId, previous: String? = nil) async -> TestWindow {
        let dialog = register(id, dialogOf: window, previous: previous)
        await runOnWindowDetected(ifConventional: dialog)
        dialog.goToIfItOpenedOnAHiddenWorkspace(isPlaceKnown: previous != nil)
        return dialog
    }

    @Test func testTheUserGoesToADialogOnAHiddenWorkspace() async {
        #expect(b.focusWorkspace())
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = await open(2, dialogOf: 1)
        assertEquals(globalFocus.windowOrNil, alert)
        assertEquals(a.isVisible, true)
        assertEquals(TestApp.shared.focusedWindow, alert) // The keys go to it, not to the window that was hidden
    }

    @Test func testADialogWaitsWhenTheSettingSaysSo() async {
        #expect(b.focusWorkspace())
        config.newDialogOnHiddenWorkspace = .waits
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = await open(2, dialogOf: 1)
        assertEquals(windows(a), [1, 2])
        assertEquals(globalFocus.workspace, b)
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    /// The user sees it: macOS and the app decide where the keys go
    @Test func testADialogOnTheShownWorkspaceLeavesTheFocus() async {
        TestWindow.new(id: 1, parent: b.rootTilingContainer)
        let focused = TestWindow.new(id: 3, parent: b.rootTilingContainer)
        #expect(focused.focusWindow())
        _ = await open(2, dialogOf: 1)
        assertEquals(globalFocus.windowOrNil, focused)
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    /// MarSpace was restarted, or the window was on another macOS Space: it didn't open now
    @Test func testAWindowFromBeforeDoesntMoveTheFocus() async {
        #expect(b.focusWorkspace())
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = await open(2, dialogOf: 1, previous: "a")
        assertEquals(globalFocus.workspace, b)
    }

    @Test func testNotWhileMarSpaceStarts() async {
        #expect(b.focusWorkspace())
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await $refreshSessionEvent.withValue(.startup) { _ = await open(2, dialogOf: 1) }
        assertEquals(windows(a), [1, 2])
        assertEquals(globalFocus.workspace, b)
    }

    /// The rule of the app moved it before its window was registered: it isn't at its window
    @Test func testADialogThatARuleMovedAwayFromWhereItOpenedDoesntMoveTheFocus() async {
        #expect(b.focusWorkspace())
        config.onWindowDetected = [WindowDetectedCallback(run: parseCommand("move-node-to-workspace c").cmdOrDie)]
        _ = await open(2, dialogOf: 1)
        assertEquals(windows(Workspace.get(byName: "c")), [2])
        assertEquals(globalFocus.workspace, b)
    }

    /// Its app doesn't list it: the Space of a window in macOS fullscreen is shown
    @Test func testADialogOnAHiddenSpaceDoesntMoveTheFocus() {
        #expect(b.focusWorkspace())
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = register(2, dialogOf: 1)
        alert.lifeStatus = .onHiddenSpace
        alert.goToIfItOpenedOnAHiddenWorkspace(isPlaceKnown: false)
        assertEquals(globalFocus.workspace, b)
    }

    /// Going there would leave the Space of the window in macOS fullscreen
    @Test func testNotOutOfAFullscreenSpace() async {
        let fullscreen = TestWindow.new(id: 3, parent: b.macOsNativeFullscreenWindowsContainer)
        #expect(fullscreen.focusWindow())
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = await open(2, dialogOf: 1)
        assertEquals(globalFocus.windowOrNil, fullscreen)
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    /// Its workspace can't be shown on that monitor without leaving the Space
    @Test func testNotOutOfAFullscreenSpaceOfTheOtherMonitor() async throws {
        let other = try twoMonitors { $0.macOsNativeFullscreenWindowsContainer }
        assertEquals(other.space, .macosFullscreen(of: Workspace.get(byName: "c")))
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = await open(2, dialogOf: 1)
        assertEquals(globalFocus.workspace, b)
        assertEquals(other.visibleWorkspace, Workspace.get(byName: "c"))
        assertEquals(TestApp.shared.focusedWindow, nil)
    }

    @Test func testTheUserGoesToADialogOnTheDesktopOfTheOtherMonitor() async throws {
        let other = try twoMonitors { $0.rootTilingContainer }
        assertEquals(other.space, .desktop)
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = await open(2, dialogOf: 1)
        assertEquals(globalFocus.windowOrNil, alert)
        assertEquals(other.visibleWorkspace, a)
        assertEquals(TestApp.shared.focusedWindow, alert)
    }

    /// The user is on the desktop of the first monitor, on b. The second one has a, hidden, and shows c
    /// - Parameter container: of c, where its window is
    /// - Returns: the second monitor
    private func twoMonitors(windowOfCIn container: (Workspace) -> NonLeafTreeNodeObject) throws -> MonitorInfo {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 1800, height: 1130)])
        gcMonitors()
        let other = try #require(globalSortedMonitorInfos.getOrNil(atIndex: 1))
        let c = Workspace.get(byName: "c")
        #expect(other.takeWorkspace(a))
        #expect(other.takeWorkspace(c))
        #expect(TestWindow.new(id: 3, parent: container(c)).focusWindow())
        #expect(b.focusWorkspace())
        assertEquals(MonitorSpace(of: globalFocus), .desktop)
        return other
    }

    // MARK: Moved together

    @Test func testDialogsGoAlongWithTheirWindow() async {
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        TestWindow.new(id: 2, parent: a.rootTilingContainer)
        _ = dialog(3, of: 1, modal: false, on: a)
        _ = dialog(4, of: 3, modal: true, on: a)
        _ = dialog(5, of: 2, modal: false, on: a)
        _ = dialog(6, of: 1, modal: false, on: Workspace.get(byName: "c")) // The user moved it there

        await move(window, to: "b")
        assertEquals(windows(a), [2, 5])
        assertEquals(windows(b), [1, 3, 4])
        assertEquals(b.mostRecentWindowRecursive, window)
    }

    /// A modal dialog has the focus: it's what a shortcut moves
    @Test func testModalDialogTakesItsWindowAlong() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        TestWindow.new(id: 2, parent: a.rootTilingContainer)
        let alert = dialog(3, of: 1, modal: true, on: a)
        _ = dialog(4, of: 1, modal: false, on: a)

        await move(alert, to: "b")
        assertEquals(windows(a), [2])
        assertEquals(windows(b), [1, 3, 4])
        assertEquals(b.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
        assertEquals(b.mostRecentWindowRecursive, alert)
    }

    /// E.g. the settings window of Xcode
    @Test func testDialogThatIsNotModalGoesAlone() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let settings = dialog(2, of: 1, modal: false, on: a)

        await move(settings, to: "b")
        assertEquals(windows(a), [1])
        assertEquals(windows(b), [2])
    }

    @Test func testDialogsGoAlongWithADraggedWindow() {
        #expect(b.focusWorkspace())
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        _ = dialog(2, of: 1, modal: false, on: a)
        // The test has one monitor: the workspace on the screen is another one than the one of the window
        let center = b.workspaceMonitorInfo.visibleRect.center
        windowIsMovedWithMouse(window, isResized: false)
        WindowDrag.shared.update(pointer: center, at: .now)
        WindowDrag.shared.releasePointerForTest = center
        WindowDrag.shared.finish()
        currentlyManipulatedWithMouseWindowId = nil

        assertEquals(windows(a), [])
        assertEquals(windows(b), [1, 2])
    }

    /// The dialog is a tile too: the two share the workspace, and the preview shows it
    @Test func testThePreviewOfADragHasTheDialogsThatGoAlong() async throws {
        #expect(b.focusWorkspace())
        let window = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let dialog = TestWindow.new(id: 2, parent: a.rootTilingContainer)
        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        let center = b.workspaceMonitorInfo.visibleRect.center
        windowIsMovedWithMouse(window, isResized: false)
        WindowDrag.shared.update(pointer: center, at: .now)
        let preview = WindowDrag.shared.preview
        assertEquals(windows(a), [1, 2]) // Only tried
        WindowDrag.shared.releasePointerForTest = center
        WindowDrag.shared.finish()
        currentlyManipulatedWithMouseWindowId = nil
        try await b.layoutWorkspace()

        assertEquals(b.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
        assertEquals(preview, [try #require(window.lastAppliedLayoutPhysicalRect)])
    }

    /// Dragged to another monitor. The test has one: the workspace on the screen is another one than the one of the window
    @Test func testDialogsGoAlongWithADraggedFloatingWindow() async throws {
        #expect(b.focusWorkspace())
        let center = b.workspaceMonitorInfo.visibleRect.center
        let window = TestWindow.new(id: 1, parent: a.floatingWindowsContainer, rect: Rect(topLeftX: center.x - 50, topLeftY: center.y - 50, width: 100, height: 100))
        _ = dialog(2, of: 1, modal: false, on: a)
        try await moveFloatingWindow(window)
        assertEquals(windows(a), [])
        assertEquals(windows(b), [1, 2])
    }

    /// The user moved the settings window away, then the rule of the app is edited: it runs on the open windows
    @Test func testAWindowRuleTakesADialogBackToItsWindow() {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let settings = dialog(2, of: 1, modal: false, on: b)
        let result = WindowRuleContext.$isRunning.withValue(true) {
            moveWindowToWorkspace(settings, a, CmdIoImpl(stdin: .emptyStdin), focusFollowsWindow: false, failIfNoop: true)
        }
        assertEquals(result, .succ)
        assertEquals(windows(a), [1, 2])
    }

    /// The rule that moves the windows of an app to its workspace runs on every new window, dialogs too
    @Test func testAWindowRuleLeavesADialogWithItsWindow() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = dialog(2, of: 1, modal: true, on: a)
        let alone = TestWindow.new(id: 3, parent: a.floatingWindowsContainer)
        config.onWindowDetected = [WindowDetectedCallback(run: parseCommand("move-node-to-workspace b").cmdOrDie)]

        await runOnWindowDetected(ifConventional: alert)
        await runOnWindowDetected(ifConventional: alone)
        assertEquals(windows(a), [1, 2])
        assertEquals(windows(b), [3])
    }

    @Test(arguments: [(true, BinaryExitCode.fail), (false, .succ)])
    func testAWindowRuleTellsThatItLeavesADialog(failIfNoop: Bool, code: BinaryExitCode) {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = dialog(2, of: 1, modal: true, on: a)
        let io = CmdIoImpl(stdin: .emptyStdin)
        let result = WindowRuleContext.$isRunning.withValue(true) {
            moveWindowToWorkspace(alert, b, io, focusFollowsWindow: false, failIfNoop: failIfNoop)
        }
        assertEquals(result, code)
        assertEquals(io.stderr, ["Window '2' is a dialog of window '1': a window rule doesn't move it away from there"])
    }
}

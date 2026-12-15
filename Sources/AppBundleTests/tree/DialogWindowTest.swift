@testable import AppBundle
import AppKit
import Common
import Testing

/// A dialog opens on the workspace of the window that it belongs to, and the two stay together (see DialogWindow.swift).
/// The app shows an alert while the user is on another workspace: it came to the user, and a window that was moved left
/// its dialog behind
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

    @Test func testAWindowRuleTellsThatItLeavesADialog() {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let alert = dialog(2, of: 1, modal: true, on: a)
        for (failIfNoop, code) in [(true, BinaryExitCode.fail), (false, .succ)] {
            let io = CmdIoImpl(stdin: .emptyStdin)
            let result = WindowRuleContext.$isRunning.withValue(true) {
                moveWindowToWorkspace(alert, b, io, focusFollowsWindow: false, failIfNoop: failIfNoop)
            }
            assertEquals(result, code)
            assertEquals(io.stderr, ["Window '2' is a dialog of window '1': a window rule doesn't move it away from there"])
        }
    }
}

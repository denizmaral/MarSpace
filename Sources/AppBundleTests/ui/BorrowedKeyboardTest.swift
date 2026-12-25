@testable import AppBundle
import AppKit
import Common
import Testing

/// Who gets the keyboard when the windows of MarSpace close
@MainActor
@Suite(.serializedGlobally)
struct BorrowedKeyboardTest {
    private let keyboard = BorrowedKeyboard { TestApp.shared.pid }
    /// Both on the workspace a. The first one has the focus and the keyboard
    private let windows: [TestWindow]

    init() {
        setUpWorkspacesForTests()
        let root = Workspace.get(byName: "a").rootTilingContainer
        windows = [TestWindow.new(id: 1, parent: root), TestWindow.new(id: 2, parent: root)]
        #expect(windows[0].focusWindow())
        windows[0].landNativeFocusForTest() // By the user: MarSpace has asked macOS for nothing
    }

    private var windowWithTheKeyboard: OpaqueWindowId? { TestApp.shared.focusedWindow?.windowId }

    /// macOS has MarSpace in front
    private func open(_ borrower: BorrowedKeyboard.Borrower) {
        keyboard.take(for: borrower)
        appForTests = nil
    }

    /// The user goes to it
    private func goTo(_ window: TestWindow) {
        keyboard.loseToAnApp()
        #expect(window.focusWindow())
        window.landNativeFocusForTest()
    }

    /// macOS goes back to the window that had the keyboard before. That one was moved away meanwhile: the one that has the focus gets it
    @Test(arguments: [(true, 2), (false, 1)] as [(Bool, OpaqueWindowId)])
    func testWhoGetsItWhenAWindowCloses(focusMoves: Bool, _ expected: OpaqueWindowId) {
        open(.window)
        if focusMoves { #expect(windows[1].focusWindow()) }
        keyboard.giveBack(from: .window, .byTheUser)
        assertEquals(windowWithTheKeyboard, expected)
    }

    /// It closes since it lost the keyboard. Who got it is known a moment later. If nobody did, macOS would go back to the window before
    @Test(arguments: [(true, false, 1), (false, true, 1), (false, false, 2)] as [(Bool, Bool, OpaqueWindowId)])
    func testWhoGetsItWhenAWindowLosesIt(isAppInFront: Bool, isAppTold: Bool, _ expected: OpaqueWindowId) async {
        open(.panel)
        #expect(windows[1].focusWindow())
        let decision = keyboard.giveBack(from: .panel, .withoutTheKeyboard)
        assertEquals(windowWithTheKeyboard, 1)
        if isAppInFront { appForTests = TestApp.shared } // MarSpace wasn't the active app yet: macOS doesn't tell that it isn't anymore
        if isAppTold { keyboard.loseToAnApp() }
        await decision?.value
        assertEquals(windowWithTheKeyboard, expected)
    }

    /// From the panel to the search or the window. An app that got the keyboard in between would take it from them: the search would close itself. The
    /// panel may still have the keyboard, macOS takes its time
    @Test(arguments: [BorrowedKeyboard.Borrower.search, .window], [BorrowedKeyboard.Closing.byTheUser, .withoutTheKeyboard])
    func testItIsHandedOnToTheNextWindow(next: BorrowedKeyboard.Borrower, closing: BorrowedKeyboard.Closing) async {
        open(.panel)
        #expect(windows[1].focusWindow())
        open(next)
        await keyboard.giveBack(from: .panel, closing)?.value
        assertEquals(windowWithTheKeyboard, 1)
        keyboard.giveBack(from: next, .byTheUser)
        assertEquals(windowWithTheKeyboard, 2)
    }

    /// The panel or the search over the open window: macOS goes back to the window, and an app would come in front of it. Also after a click on the window
    /// under them, which gets the keyboard after they lost it
    @Test(arguments: [BorrowedKeyboard.Borrower.search, .panel], [BorrowedKeyboard.Closing.byTheUser, .withoutTheKeyboard])
    func testTheWindowUnderItGetsItBack(over: BorrowedKeyboard.Borrower, closing: BorrowedKeyboard.Closing) async {
        open(.window)
        open(over)
        #expect(windows[1].focusWindow())
        let decision = keyboard.giveBack(from: over, closing)
        keyboard.take(for: .window) // It became the key window again
        await decision?.value
        assertEquals(windowWithTheKeyboard, 1)
        keyboard.giveBack(from: .window, .byTheUser)
        assertEquals(windowWithTheKeyboard, 2)
    }

    /// The user went to a window of another app and came back to the window of MarSpace: from then on it counts anew. Then they drop that app's window
    /// on another workspace: macOS would go there. The panel and the search over the window go away when they lose the keyboard
    @Test(arguments: [nil, .panel, .search] as [BorrowedKeyboard.Borrower?])
    func testAWindowThatLostItToAnAppBorrowsItAgain(over: BorrowedKeyboard.Borrower?) async {
        open(.window)
        if let over {
            open(over)
            let decision = keyboard.giveBack(from: over, .withoutTheKeyboard)
            goTo(windows[1])
            await decision?.value
        } else {
            goTo(windows[1])
        }
        open(.window)
        #expect(windows[0].focusWindow())
        keyboard.giveBack(from: .window, .byTheUser)
        assertEquals(windowWithTheKeyboard, 1)
    }

    /// macOS tells the app, not its windows
    @Test func testTheAppIsToldThatItLostTheKeyboard() {
        let keyboard = BorrowedKeyboard.shared
        defer { keyboard.loseToAnApp() }
        keyboard.take(for: .window)
        MarSpaceAppDelegate().applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
        #expect(windows[1].focusWindow())
        keyboard.take(for: .window)
        keyboard.giveBack(from: .window, .byTheUser)
        assertEquals(windowWithTheKeyboard, 1) // Nothing changed since: macOS goes back by itself
    }

    /// macOS goes back to the app before, whose window is on another workspace. The user stays where they are. The search didn't bring MarSpace to
    /// the front: whoever comes to the front after it is chosen by the user
    @Test(arguments: [(.window, "b"), (.panel, "b"), (.search, "a")] as [(BorrowedKeyboard.Borrower, String)])
    func testOnAnEmptyWorkspace(borrower: BorrowedKeyboard.Borrower, _ expected: String) async throws {
        #expect(Workspace.get(byName: "b").focusWorkspace())
        open(borrower)
        keyboard.giveBack(from: borrower, .byTheUser)
        windows[0].landNativeFocusForTest()
        _ = try await runLightSession(.menuBarButton, .forceRun) {}
        assertEquals(globalFocus.workspace.name, expected)
    }

    @Test func testTheAppBeforeMarSpace() {
        let terminal = FrontmostHistory(pid: 7)
        assertEquals(terminal.app(before: 1), 7) // macOS doesn't have MarSpace in front yet
        assertEquals(terminal.changed(to: 1, at: .now).app(before: 1), 7)
    }
}

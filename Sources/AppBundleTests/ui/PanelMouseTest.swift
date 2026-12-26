@testable import AppBundle
import AppKit
import Common
import Testing

/// The panel as the mouse and the keys use it, through the events of its window
@MainActor
@Suite(.serializedGlobally)
struct PanelMouseTest {
    init() { setUpWorkspacesForTests() }

    /// The keyboard is the one of whoever works at the Mac: macOS gives it none with a click, and that it has it is said with `tookTheKeyboard()`
    private final class PanelWithoutTheKeyboard: PanelWindow {
        override var canBecomeKey: Bool { false }
        override func becomeKey() { Issue.record("AppKit would take the keyboard here") }
    }

    private struct Panel {
        let window: PanelWindow
        let model: PanelModel
        let mouse: WindowMouse
        let taken: ExitsForTest
        let keyboard: BorrowedKeyboard

        @MainActor
        func type(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0,
            )))
        }

        /// In the middle of the window from left to right
        /// - Parameter height: from its top, in parts of it
        @MainActor
        func point(_ window: OpaqueWindowId, on workspace: String, _ height: CGFloat) throws -> CGPoint {
            let desk = Desk.shared.picture
            let plan = MapPlan(desk, on: PanelView.stage)
            let frame = try #require(DeskSurface(picture: desk, plan: plan).frame(of: window))
            // The map is in the panel, under its head
            let (card, screen) = (try mouse.frame(of: "Workspace \(workspace)"), try #require(plan.screens[workspace]))
            return CGPoint(x: card.minX + frame.midX - screen.minX, y: card.minY + frame.minY + frame.height * height - screen.minY)
        }

        /// A session has to run first
        @MainActor
        func wait(until isSo: () -> Bool) async throws {
            for _ in 0 ..< 100 where !isSo() { try await Task.sleep(for: .milliseconds(20)) }
            #expect(isSo())
        }
    }

    /// - Parameter change: of the desk that ``withPanelDesk(style:favorites:_:)`` sets up, before the panel opens
    private func withThePanel(
        style: MenuBarStyle = .workspaceApps, page: PanelModel.Page = .workspaces, updates: UpdateController = .shared, on change: () -> Void = {},
        _ body: (Panel) async throws -> Void,
    ) async throws {
        try await withPanelDesk(style: style) {
            change()
            Desk.shared.takePicture()
            let taken = ExitsForTest()
            let model = PanelModel(updates: updates, page: page, exits: taken.exits)
            let keyboard = BorrowedKeyboard { TestApp.shared.pid }
            let window = PanelWithoutTheKeyboard(model, maxHeight: 1029, keyboard: keyboard)
            taken.whenClosed = { [weak window] in window?.end($0) }
            defer { window.end(.byTheUser) }
            window.setContentSize(try #require(window.contentView).fittingSize)
            try await body(Panel(window: window, model: model, mouse: try await WindowMouse(window), taken: taken, keyboard: keyboard))
        }
    }

    // MARK: - A new version

    /// The row is there while there is something to do about a new version, and its button does it
    @Test func testAClickUpdatesMarSpace() async throws {
        let world = UpdateWorld()
        let updates = world.updates()
        try await withThePanel(updates: updates) { panel in
            #expect(throws: (any Error).self) { try panel.mouse.frame(of: "Check Now") }
        }
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        world.showsFullscreenSpace = true
        try await withThePanel(updates: updates) { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Update and Restart"))
            await world.settle()
            assertEquals(world.staged, ["1.0.1"])
            assertEquals(updates.state, .ready(UpdateWorld.update("1.0.1")))
        }
        world.showsFullscreenSpace = false
        try await withThePanel(updates: updates) { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Restart"))
            assertEquals(world.quits, 1)
        }
        await world.end(updates)
    }

    @Test func testAClickChecksAgainAfterAFailure() async throws {
        let world = UpdateWorld()
        let updates = world.updates()
        updates.cameBack(insteadOf: "1.0.1")
        try await withThePanel(updates: updates) { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Check Now"))
            await world.settle()
            assertEquals(world.checks, [.now])
        }
        await world.end(updates)
    }

    // MARK: - The workspaces

    @Test func testAClickGoesToTheWorkspaceAndThePanelCloses() async throws {
        try await withThePanel { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Workspace C"))
            try await panel.wait { panel.taken.list == [.close] }
            assertEquals(globalFocus.workspace.name, "C")
        }
    }

    @Test func testTheKeyOfAWorkspaceGoesThere() async throws {
        try await withThePanel { panel in
            try panel.type("q", .command) // Quits, or whatever: it isn't the workspace Q
            try panel.type("c", .control)
            try panel.type("c")
            try await panel.wait { panel.taken.list.last == .close }
            assertEquals(globalFocus.workspace.name, "C")
        }
    }

    /// In the row of the menu bar item. A style without a row has none to keep it in, and nothing would show that something happened
    @Test func testOptionAndTheKeyOfAWorkspaceKeepsItInTheRow() async throws {
        try await withThePanel(style: .pills) { panel in
            try panel.type("g", .option)
            assertEquals(TrayMenuModel.shared.experimentalUISettings.favoriteWorkspaces, ["G"])
            assertEquals(panel.taken.list, [])
        }
        try await withThePanel(style: .workspaceApps) { panel in
            try panel.type("g", .option)
            assertEquals(TrayMenuModel.shared.experimentalUISettings.favoriteWorkspaces, [])
        }
        assertEquals(globalFocus.workspace.name, "T")
    }

    /// Six windows in three columns, as small as the panel draws them. Dropped at once, without holding the mouse still. The last window of a column
    /// lies at the edge of the screen: there is a place beneath it too, before the one along the whole edge
    @Test(arguments: [(102, [.window(102), .window(106), .window(103)]), (103, [.window(102), .window(103), .window(106)])] as [(OpaqueWindowId, [LayoutDescription])], ["T", "C"])
    func testAWindowGoesBeneathAnotherOne(_ target: (window: OpaqueWindowId, column: [LayoutDescription]), from source: String) async throws {
        try await withThePanel(on: {
            let workspace = Workspace.get(byName: "T")
            for window in workspace.allLeafWindowsRecursive { window.unbindFromParent() }
            let root = workspace.rootTilingContainer
            TestWindow.new(id: 101, parent: root)
            let columns = (0 ..< 2).map { _ in TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
            for id in [102, 103] as [OpaqueWindowId] { TestWindow.new(id: id, parent: columns[0]) }
            for id in [104, 105] as [OpaqueWindowId] { TestWindow.new(id: id, parent: columns[1]) }
            TestWindow.new(id: 106, parent: source == "T" ? columns[1] : Workspace.get(byName: source).rootTilingContainer)
        }) { panel in
            let end = try panel.point(target.window, on: "T", 0.8)
            try await panel.mouse.drag(from: try panel.point(106, on: source, 0.5), to: end)
            try await panel.mouse.release(at: end)
            try await panel.wait { panel.model.hand.held == nil }
            let columns: [LayoutDescription] = [.window(101), .v_tiles(target.column), .v_tiles([.window(104), .window(105)])]
            assertEquals(Workspace.get(byName: "T").rootTilingContainer.layoutDescription, .h_tiles(columns))
            assertEquals(globalFocus.workspace.name, "T")
        }
    }

    /// What macOS tells when the user leaves the panel
    enum Event {
        case escape, click(onTheMenuBar: Bool), panelLosesTheKeyboard, appGetsTheKeyboard
    }

    /// The panel stays open, and the user in it. How they leave it says who gets the keyboard. macOS would go back to the window that was moved away, and
    /// the user with it: the window with the focus gets it, unless they went to another one. Then nothing may be asked for: it would undo that.
    /// The events of one click come in any order
    @Test(arguments: [
        ([.escape], true),
        ([.click(onTheMenuBar: true), .panelLosesTheKeyboard], true), ([.panelLosesTheKeyboard, .click(onTheMenuBar: true)], true),
        ([.click(onTheMenuBar: false), .panelLosesTheKeyboard, .appGetsTheKeyboard], false),
        ([.panelLosesTheKeyboard, .appGetsTheKeyboard, .click(onTheMenuBar: false)], false),
        ([.panelLosesTheKeyboard, .appGetsTheKeyboard], false), ([.appGetsTheKeyboard, .panelLosesTheKeyboard], false), // cmd-tab
    ] as [([Event], Bool)])
    func testAWindowIsDraggedToAnotherWorkspace(events: [Event], isGivenBack: Bool) async throws {
        try await withThePanel { panel in
            let moved = try #require(globalFocus.windowOrNil as? TestWindow)
            moved.landNativeFocusForTest()
            panel.window.tookTheKeyboard()
            let start = try panel.point(moved.windowId, on: "T", 0.5)
            let end = try panel.mouse.middle(of: "Workspace C")
            try await panel.mouse.drag(from: start, to: end)
            assertEquals(panel.model.hand.held?.target, "C")
            try await panel.mouse.release(at: end)
            try await panel.wait { panel.model.hand.held == nil && moved.nodeWorkspace?.name == "C" }
            assertEquals(panel.taken.list, [])
            assertEquals(globalFocus.workspace.name, "T")
            assertEquals(TestApp.shared.focusedWindow?.windowId, moved.windowId) // As before: no window came to the front

            // MarSpace is in front. Not before: in tests it has no key window then (`MarSpaceInFront.now`), and a session would give the keyboard away
            appForTests = nil
            for event in events {
                switch event {
                    case .escape: panel.window.cancelOperation(nil)
                    case .click(let onTheMenuBar): panel.window.clickedBeside(onTheMenuBar: onTheMenuBar)
                    case .panelLosesTheKeyboard: panel.window.lostTheKeyboard()
                    case .appGetsTheKeyboard:
                        appForTests = moved.app
                        panel.keyboard.loseToAnApp()
                }
            }
            assertEquals(panel.taken.list, [.close])
            try await Task.sleep(for: .milliseconds(50)) // The event is over
            let focused = try #require(globalFocus.windowOrNil)
            #expect(focused !== moved)
            assertEquals(TestApp.shared.focusedWindow?.windowId, isGivenBack ? focused.windowId : moved.windowId)
        }
    }

    /// It stays open while the user follows the steps in System Settings, and they come back to it
    @Test func testThePanelBorrowsTheKeyboardAnewWhenItGetsItAgain() async throws {
        try await withThePanel { panel in
            let windows = Workspace.get(byName: "T").rootTilingContainer.children.compactMap { $0 as? TestWindow }
            #expect(windows[0].focusWindow())
            panel.window.tookTheKeyboard()
            panel.keyboard.loseToAnApp()
            #expect(windows[1].focusWindow())
            windows[1].landNativeFocusForTest()
            panel.window.tookTheKeyboard()
            #expect(windows[0].focusWindow())
            panel.window.end(.byTheUser)
            assertEquals(TestApp.shared.focusedWindow, windows[0])
        }
    }

    /// No window gets the keyboard there. macOS goes back to the app that was in front before the panel, and that isn't the user's choice
    @Test func testTheUserStaysOnAnEmptyWorkspaceWhenThePanelCloses() async throws {
        try await withThePanel { panel in
            let before = try #require(globalFocus.windowOrNil as? TestWindow)
            before.landNativeFocusForTest()
            panel.window.tookTheKeyboard()
            try panel.type("z")
            try await panel.wait { panel.taken.list == [.close] }
            assertEquals(globalFocus.workspace.name, "Z")
            before.landNativeFocusForTest()
            _ = try await runLightSession(.menuBarButton, .forceRun) {}
            assertEquals(globalFocus.workspace.name, "Z")
        }
    }

    /// The click arrives, and is answered
    @Test(arguments: [false, true])
    func testWhileMarSpaceIsOffThePanelSaysSo(isKey: Bool) async throws {
        defer { EngineState.shared.isEnabled = true }
        try await withThePanel(on: { EngineState.shared.isEnabled = false }) { panel in
            if isKey { try panel.type("c") } else { try await panel.mouse.click(try panel.mouse.middle(of: "Workspace C")) }
            try await panel.wait { panel.model.refusal != nil }
            try await Task.sleep(for: .milliseconds(400)) // It has come in
            let note = try panel.mouse.frame(of: DeskAction.Refusal.marSpaceIsOff.message)
            #expect(CGRect(origin: .zero, size: panel.window.frame.size).contains(note), "\(note)")
            assertEquals(panel.taken.list, [])
            assertEquals(globalFocus.workspace.name, "T")
        }
    }

    // MARK: - The pages and the exits

    @Test(arguments: [("Open", .window(showsHealth: false)), ("Search", .search)] as [(String, ExitsForTest.Exit)])
    func testAButtonClosesThePanelAndOpensWhatItSays(title: String, _ exit: ExitsForTest.Exit) async throws {
        try await withThePanel { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: title))
            assertEquals(panel.taken.list, [exit, .close])
        }
    }

    @Test func testTheLightLeadsToWhatWasChecked() async throws {
        try await withThePanel { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: Health.now().title))
            assertEquals(panel.taken.list, [.window(showsHealth: true), .close])
        }
    }

    @Test func testQuit() async throws {
        try await withThePanel { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Quit"))
            assertEquals(panel.taken.list, [.quit])
        }
    }

    /// The row of the workspaces is there for a style that has one. Escape goes back one step at a time
    @Test func testTheStyleIsChosenOnThePageOfTheMenuBar() async throws {
        try await withThePanel { panel in
            try await panel.mouse.click(try panel.mouse.middle(of: "Menu Bar"))
            try await Task.sleep(for: .milliseconds(400))
            #expect(throws: (any Error).self) { try panel.mouse.frame(of: "Workspaces in the row") }
            try await panel.mouse.click(try panel.mouse.middle(of: "Pills"))
            try await Task.sleep(for: .milliseconds(400))
            assertEquals(TrayMenuModel.shared.experimentalUISettings.displayStyle, .pills)
            _ = try panel.mouse.frame(of: "Workspaces in the row")
            panel.window.cancelOperation(nil)
            assertEquals(panel.model.page, .workspaces)
            assertEquals(panel.taken.list, [])
            panel.window.cancelOperation(nil)
            assertEquals(panel.taken.list, [.close])
        }
    }

    /// The mouse doesn't leave a card that goes away under it
    @Test(arguments: [true, false])
    func testAPreviewedStyleEndsWithThePage(closes: Bool) async throws {
        try await withThePanel(page: .menuBar) { panel in
            TrayMenuModel.shared.previewMenuBarStyle(.dots)
            if closes { panel.window.end(.byTheUser) } else { panel.model.toggleMenuBar() }
            try await panel.wait { TrayMenuModel.shared.previewStyle == nil }
        }
    }

    @Test func testThePanelClosesWhenItLosesTheKeyboard() async throws {
        try await withThePanel { panel in
            panel.window.lostTheKeyboard()
            assertEquals(panel.taken.list, [.close])
        }
    }

    @Test func testWithoutThePermissionThePanelHasTheSteps() async throws {
        try await withThePanel { panel in
            EngineState.shared.mayControlWindows = false
            try await Task.sleep(for: .milliseconds(400))
            #expect(throws: (any Error).self) { try panel.mouse.frame(of: "Workspace C") }
            let button = switch WindowControlPermission.shared.procedure {
                case .dialog: "Give Permission"
                case .list: "Open System Settings"
            }
            _ = try panel.mouse.frame(of: button) // Not pressed: it opens System Settings
        }
    }
}

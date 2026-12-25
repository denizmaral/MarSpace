@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// Move and Resize take a floating window in steps. The screens are 1920 by 1080, a step is 50 points
@MainActor
@Suite(.serializedGlobally)
struct FloatingByKeysTest {
    private let workspace: Workspace
    private let window: TestWindow

    init() async throws {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "here")
        _ = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))
        window = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        #expect(window.focusWindow())
        window.landNativeFocusForTest()
        try await put(100, 200)
    }

    private func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 800, _ height: CGFloat = 600) -> Rect {
        Rect(topLeftX: x, topLeftY: y, width: width, height: height)
    }

    private var screen: Rect { workspace.workspaceMonitorInfo.visibleRect }

    /// The user drags it there
    private func put(_ x: CGFloat, _ y: CGFloat) async throws {
        window.axRectForTest = frame(x, y)
        window.invalidateSentFrame()
        try await runLightSession(.hotkeyBinding, .forceRun) {}
    }

    /// Where the window is after the shortcut was pressed `times` times
    @discardableResult
    private func press(_ action: Action, times: Int = 1) async throws -> Rect? {
        guard case .cmd(let commands) = action.command else { Issue.record("\(action) has no command"); return nil }
        for _ in 0 ..< times { try await runShortcut(.forceRun) { commands } }
        return window.axRectForTest
    }

    private func run(_ command: String) async throws -> CmdResult {
        try await runLightSession(.menuBarButton, .forceRun) { await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin) }
    }

    @Test func testAMoveIsAStep() async throws {
        assertEquals(try await press(.move(.right)), frame(150, 200))
        assertEquals(try await press(.move(.down), times: 2), frame(150, 300))
        assertEquals(try await press(.move(.left)), frame(100, 300))
        assertEquals(try await press(.move(.up)), frame(100, 250))
        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }

    /// The last step is as long as there is room, and nothing is beyond the only screen
    @Test func testItStopsAtTheEdgeOfTheScreen() async throws {
        try await put(30, 200)
        assertEquals(try await press(.move(.left)), frame(0, 200))
        assertEquals(try await press(.move(.left)), frame(0, 200))
        assertEquals(try await press(.move(.down), times: 20)?.maxY, screen.maxY)
    }

    /// The user dragged it half out of the screen: no key pulls it back in the direction in which it's out
    @Test func testItIsNotPulledBackFromBeyondTheEdge() async throws {
        try await put(-300, 200)
        assertEquals(try await press(.move(.left)), frame(-300, 200))
        assertEquals(try await press(.move(.down)), frame(-300, 250))
        assertEquals(try await press(.resize(.width, .subtract(50))), frame(-275, 250, 750))
        assertEquals(try await press(.move(.right)), frame(-225, 250, 750))
    }

    /// The focus follows the mouse: a pointer that stays behind would give it to the next window
    @Test func testThePointerGoesAlong() async throws {
        config.focusFollowsMouse = true
        mouseLocationForTest = CGPoint(x: 120, y: 500) // 20 points from the left edge of the window
        try await press(.move(.right))
        assertEquals(mouseLocationForTest, CGPoint(x: 170, y: 500))
        try await press(.move(.left)) // It's still on the window
        assertEquals(mouseLocationForTest, CGPoint(x: 170, y: 500))
    }

    /// Two monitors side by side
    private func addMonitor(showing name: String) -> Workspace {
        let size = CGSize(width: 1920, height: 1080)
        setTestMonitorSizes([size, size])
        gcMonitors()
        let other = Workspace.get(byName: name)
        #expect(globalSortedMonitorInfos[1].setVisibleWorkspace(other))
        return other
    }

    @Test func testAtTheEdgeItGoesOnToTheNextMonitorAndBack() async throws {
        let other = addMonitor(showing: "other")
        try await put(1120, 200) // At the right edge
        assertEquals(try await press(.move(.right)), frame(1920, 200)) // At the left one of the other
        assertEquals(window.nodeWorkspace, other)
        assertEquals(globalFocus.windowOrNil, window)
        assertEquals(try await press(.move(.left)), frame(1120, 200))
        assertEquals(window.nodeWorkspace, workspace)
    }

    /// It's a tile on the workspace that tiles, and floats again where it was
    @Test func testAFloatingWorkspaceRemembersWhereItWas() async throws {
        let floating = addMonitor(showing: "floating")
        _ = try await run("workspace-layout --workspace floating floating")
        _ = try await run("layout tiling")
        _ = try await run("move-node-to-workspace --focus-follows-window floating")
        #expect(window.isFloatedByWorkspaceLayout)
        try await put(1920, 300)
        assertEquals(try await press(.move(.down)), frame(1920, 350))
        try await press(.move(.left))
        assertEquals(window.nodeWorkspace, workspace)
        #expect(!window.isFloating)
        _ = try await run("move-node-to-workspace --focus-follows-window floating")
        assertEquals(window.nodeWorkspace, floating)
        assertEquals(window.axRectForTest, frame(1920, 350))
    }

    /// A changed rule runs on the open windows: a dialog stays with its window, and where it is
    @Test func testARuleLeavesADialogWhereItIs() async throws {
        _ = addMonitor(showing: "other")
        try await put(1120, 200)
        window.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        try await runLightSession(.hotkeyBinding, .forceRun) {
            await WindowRuleContext.$isRunning.withValue(true) {
                _ = await parseCommand("move --boundaries all-monitors-outer-frame right").cmdOrDie.run(.defaultEnv, .emptyStdin)
            }
        }
        assertEquals(window.nodeWorkspace, workspace)
        assertEquals(window.axRectForTest, frame(1120, 200))
    }

    /// The command line without `--boundaries` stays on the monitor, and says that it's at the edge if it's asked to
    @Test func testTheBoundariesOfTheCommandLine() async throws {
        _ = addMonitor(showing: "other")
        try await put(1120, 200)
        assertEquals(try await run("move right").exitCode.rawValue, BinaryExitCode.succ.rawValue)
        assertEquals(try await run("move --boundaries-action fail right").exitCode.rawValue, BinaryExitCode.fail.rawValue)
        assertEquals(window.axRectForTest, frame(1120, 200))
    }

    @Test func testItGrowsAroundItsMiddle() async throws {
        assertEquals(try await press(.resize(.smart, .add(50))), frame(75, 175, 850, 650))
        assertEquals(try await press(.resize(.smart, .subtract(50))), frame(100, 200))
        assertEquals(try await press(.resize(.width, .add(100))), frame(50, 200, 900))
        assertEquals(try await press(.resize(.height, .set(400))), frame(50, 300, 900, 400))
    }

    @Test func testItGrowsUpToTheScreenAndShrinksToATwentieth() async throws {
        assertEquals(try await press(.resize(.smart, .add(50)), times: 40), screen)
        assertEquals(try await press(.resize(.smart, .subtract(50)), times: 60)?.size, CGSize(width: screen.width * 0.05, height: screen.height * 0.05))
    }

    /// The app gives it no room beyond the edge: it's asked again where it has some
    @Test func testAWindowAtTheEdgeGrows() async throws {
        window.screenItIsKeptOnForTest = screen
        try await put(screen.maxX - 800, screen.maxY - 600)
        assertEquals(try await press(.resize(.smart, .add(50))), frame(screen.maxX - 850, screen.maxY - 650, 850, 650))
    }

    /// A window that its app keeps as big as it is doesn't wander off while the keys are held, and isn't moved to and fro
    @Test func testAWindowThatRefusesTheSizeStaysWhereItIs() async throws {
        window.minimumSizeForTest = CGSize(width: 780, height: 600)
        assertEquals(try await press(.resize(.smart, .subtract(50)), times: 6), frame(110, 200, 780))
        #expect(window.placesForTest.allSatisfy { $0 == CGPoint(x: 110, y: 200) })
    }

    /// Many dialogs are like that, and dialogs float
    @Test func testAWindowOfAFixedSizeMoves() async throws {
        window.isOfAFixedSizeForTest = true
        assertEquals(try await press(.move(.right)), frame(150, 200))
        assertEquals(try await press(.resize(.smart, .add(50))), frame(150, 200))
        assertEquals(try await press(.popOut(.toggle))?.center, Rect(topLeftX: 310, topLeftY: 90, width: 1300, height: 900).center)
        assertEquals(window.axRectForTest?.size, CGSize(width: 800, height: 600))
        assertEquals(try await press(.popOut(.toggle)), frame(150, 200))
    }

    /// It has room there: nothing to try anywhere else
    @Test func testAWindowAtItsMaximumIsNotMovedToAndFro() async throws {
        window.maximumSizeForTest = CGSize(width: 800, height: 600)
        assertEquals(try await press(.resize(.smart, .add(50)), times: 3), frame(100, 200))
        #expect(window.placesForTest.allSatisfy { $0 == CGPoint(x: 100, y: 200) })
    }

    /// At the edge, where the bigger window would have to make room
    @Test func testAWindowThatRefusesToGrowStaysWhereItIs() async throws {
        window.maximumSizeForTest = CGSize(width: 800, height: 600)
        try await put(screen.maxX - 800, 200)
        assertEquals(try await press(.resize(.smart, .add(50)), times: 6), frame(screen.maxX - 800, 200))
    }

    /// Its workspace isn't shown: it waits in its corner, and has its new place when the workspace is shown
    @Test func testAHiddenWindowIsPlacedWhenItIsShown() async throws {
        _ = try await run("workspace other")
        #expect(window.isHiddenInCorner)
        let corner = window.axRectForTest
        _ = try await run("resize --window-id 2 smart +50")
        _ = try await run("move --window-id 2 right")
        assertEquals(window.axRectForTest, corner)
        _ = try await run("workspace here")
        assertEquals(window.axRectForTest, frame(125, 175, 850, 650))
    }

    @Test func testWhyAWindowIsNotResized() async throws {
        for dimension in ["smart", "height"] { // Along the only container, and where there is none
            assertEquals(try await run("resize --window-id 1 \(dimension) +50").stderr, ["The window has no neighbor that could give or take the space"])
        }
        _ = try await run("workspace empty")
        assertEquals(try await run("resize smart +50").stderr, [noWindowIsFocused])
    }
}

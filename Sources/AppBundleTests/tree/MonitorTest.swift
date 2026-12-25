@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// The external display is unplugged and the built-in one opened: the only screen is another one, at the same place.
/// The windows were laid out for the external display (and fought macOS, which kept them on the smaller screen)
@MainActor
@Suite(.serializedGlobally)
struct MonitorTest {
    init() { setUpWorkspacesForTests() }

    @Test func testMonitorFollowsTheScreenThatTookItsPlace() async throws {
        defer { gcMonitors() } // The monitor of the tests again
        let monitor = mainMonitorInfo.toMonitorOrRearrangeMonitors()
        let workspace = globalFocus.workspace
        let windows = [TestWindow.new(id: 1, parent: workspace.rootTilingContainer), TestWindow.new(id: 2, parent: workspace.rootTilingContainer)]

        let builtIn = ScreenForTest(name: "Built-in Retina Display", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1800, height: 1169))
        gcMonitors([builtIn])
        #expect(mainMonitorInfo.toMonitorOrRearrangeMonitors() === monitor) // With its workspaces
        assertEquals(workspace.workspaceMonitorInfo.rect, builtIn.rect)

        try await workspace.layoutWorkspace()
        assertEquals(windows.map { $0.lastAppliedLayoutPhysicalRect?.width }, [900, 900])
        assertEquals(windows.map { $0.lastAppliedLayoutPhysicalRect?.minY }, [40, 40])
    }

    @Test func testTwoEqualMonitorsHaveTwoPositions() throws {
        let size = CGSize(width: 1920, height: 1080)
        setTestMonitorSizes([size, size])
        gcMonitors()
        let positions = globalSortedMonitorInfos.map(\.position)
        assertEquals(positions.map(\.topLeftCorner), [.zero, CGPoint(x: 1920, y: 0)])
        let second = try #require(positions.last)
        assertEquals(second.monitorInfo?.monitorId_oneBased, 2)

        resetTestMonitors() // It's unplugged
        gcMonitors()
        assertEquals(second.monitorInfo?.monitorId_oneBased, nil)
        assertEquals(MonitorPosition.ofMainMonitor.monitorInfo?.monitorId_oneBased, 1)
    }

    /// The number of a monitor counts from the left. The focus is where it was: no callback runs, and `focus-back-and-forth` knows
    /// where it came from
    @Test func testAMonitorThatJoinsOnTheLeftIsNoChangeOfTheFocus() async {
        let workspace = globalFocus.workspace
        let windows = await focusTwoWindows(of: workspace)
        moveTheFocusOnEveryCallback()

        setTestMonitors([
            Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            Rect(topLeftX: -1920, topLeftY: 0, width: 1920, height: 1080),
        ])
        gcMonitors()
        assertEquals(workspace.workspaceMonitorInfo.monitorId_oneBased, 2)
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(globalFocus.workspace, workspace)
        assertEquals(prevFocus?.windowOrNil, windows[0])
    }

    /// The position of a monitor depends on its neighbor: the second one moves when the first one gets another resolution
    @Test func testANeighborThatGetsNarrowerIsNoChangeOfTheFocus() async {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1080)])
        gcMonitors()
        let second = Workspace.get(byName: "second")
        #expect(globalSortedMonitorInfos[1].takeWorkspace(second))
        let windows = await focusTwoWindows(of: second)
        moveTheFocusOnEveryCallback()

        setTestMonitorSizes([CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080)])
        gcMonitors()
        assertEquals(second.workspaceMonitorInfo.position.topLeftCorner, CGPoint(x: 1512, y: 0))
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(globalFocus.workspace, second)
        assertEquals(prevFocus?.windowOrNil, windows[0])
    }

    /// The focus is never on a workspace that nobody sees: the one that takes its place gets it. One that has it keeps it wherever it goes
    @Test func testAWorkspaceThatTakesThePlaceOfTheFocusedOneGetsTheFocus() {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1080)])
        gcMonitors()
        let (here, there) = (Workspace.get(byName: "here"), Workspace.get(byName: "there"))
        #expect(globalSortedMonitorInfos[1].takeWorkspace(there))
        #expect(here.focusWorkspace())
        #expect(globalSortedMonitorInfos[0].takeWorkspace(there))
        assertEquals(globalFocus.workspace, there)
        #expect(globalSortedMonitorInfos[1].takeWorkspace(there))
        assertEquals(globalFocus.workspace, there)
        #expect(globalSortedMonitorInfos[1].takeWorkspace(here))
        assertEquals(globalFocus.workspace, here)
    }

    /// The second one has the focus at the end
    private func focusTwoWindows(of workspace: Workspace) async -> [TestWindow] {
        let windows = [1, 2].map { TestWindow.new(id: $0, parent: workspace.rootTilingContainer) }
        for window in windows {
            #expect(window.focusWindow())
            await checkOnFocusChangedCallbacks_nonCancellable()
        }
        return windows
    }

    private func moveTheFocusOnEveryCallback() {
        config.onFocusChanged = parseCommand("workspace focus-changed").cmdOrDie
        config.onFocusedMonitorChanged = parseCommand("workspace monitor-changed").cmdOrDie
    }

    /// The Dock settles after the screen
    @Test func testMonitorFollowsTheDock() async throws {
        defer { gcMonitors() }
        let workspace = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: 1800, height: 1169)
        gcMonitors([ScreenForTest(name: "Built-in Retina Display", rect: rect)])
        gcMonitors([ScreenForTest(name: "Built-in Retina Display", rect: rect, dockHeight: 90)])

        assertEquals(workspace.workspaceMonitorInfo.visibleRect.maxY, 1079)
        try await workspace.layoutWorkspace()
        #expect(try #require(window.lastAppliedLayoutPhysicalRect).maxY <= 1079) // Above the Dock
    }

    @Test func testNoScreenKeepsTheMonitors() {
        defer { gcMonitors() }
        let monitor = mainMonitorInfo.toMonitorOrRearrangeMonitors()
        let rect = monitor.info.rect
        gcMonitors([]) // Between two configurations of the displays
        #expect(mainMonitorInfo.toMonitorOrRearrangeMonitors() === monitor)
        assertEquals(monitor.info.rect, rect)
    }
}

private struct ScreenForTest: MonitorInfo {
    let monitorAppKitNsScreenScreensId = 1
    let name: String
    let rect: Rect
    var dockHeight: CGFloat = 0
    var visibleRect: Rect {
        Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY + 40, width: rect.width, height: rect.height - 40 - dockHeight)
    }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
    let isMain = true
}

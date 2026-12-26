@testable import AppBundle
import Common
import Testing

/// What the monitors show
@MainActor
@Suite(.serializedGlobally)
struct MonitorSpacesTest {
    init() { setUpWorkspacesForTests() }

    /// The focused window goes to macOS fullscreen and back, the focus stays: the monitor of the focus shows what it shows
    @Test func testTheFocusedWindowEntersAndLeavesMacosFullscreen() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        #expect(window.focusWindow())
        assertEquals(mainMonitorInfo.space, .desktop)

        window.bind(to: workspace.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER, index: INDEX_BIND_LAST)
        assertEquals(mainMonitorInfo.space, .macosFullscreen(of: workspace))

        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        assertEquals(mainMonitorInfo.space, .desktop)
    }

    /// The dialog floats on the workspace of its window, and is over it
    @Test func testADialogOfAWindowInMacosFullscreen() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer)
        let dialog = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        #expect(dialog.focusWindow())
        assertEquals(mainMonitorInfo.space, .desktop) // A floating window like any other

        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        assertEquals(mainMonitorInfo.space, .macosFullscreen(of: workspace))
        assertEquals(mainMonitorInfo.desktop, .covered)

        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        assertEquals(mainMonitorInfo.space, .desktop)
    }

    /// Settings on the desktop of one monitor, and their window in fullscreen on the other one
    @Test func testADialogOnAnotherMonitorThanItsWindowInMacosFullscreen() {
        setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)])
        gcMonitors()
        let monitors = globalSortedMonitorInfos
        let (workspace, elsewhere) = (Workspace.get(byName: name), Workspace.get(byName: "elsewhere"))
        #expect(monitors[0].takeWorkspace(workspace) && monitors[1].takeWorkspace(elsewhere))
        TestWindow.new(id: 1, parent: elsewhere.macOsNativeFullscreenWindowsContainer)
        let dialog = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        #expect(dialog.focusWindow())
        assertEquals(monitors[0].space, .desktop)
        #expect(elsewhere.focusWorkspace())
        assertEquals(monitors.map(\.space), [.desktop, .macosFullscreen(of: elsewhere)])
    }

    /// It has the focus on the desktop, and the Space of its window isn't shown
    @Test func testADialogOnTheDesktopWhileItsWindowIsInMacosFullscreen() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer)
        let dialog = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        window.lifeStatus = .onHiddenSpace
        #expect(dialog.focusWindow())
        assertEquals(mainMonitorInfo.space, .desktop)
    }

    /// What the tiles tell where the focus doesn't: those of the other workspaces too, and of this monitor only
    @Test func testTheTilesAreOnAHiddenSpace() {
        setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)])
        gcMonitors()
        let monitors = globalSortedMonitorInfos
        let (shown, hidden, elsewhere) = (Workspace.get(byName: name), Workspace.get(byName: "hidden"), Workspace.get(byName: "elsewhere"))
        #expect(monitors[0].takeWorkspace(hidden) && monitors[0].takeWorkspace(shown) && monitors[1].takeWorkspace(elsewhere))
        #expect(shown.focusWorkspace())
        assertEquals(monitors[0].desktop, .shown) // Without a tile

        let tiles = [shown, hidden].enumerated().map { TestWindow.new(id: OpaqueWindowId(UInt64($0.offset + 1)), parent: $0.element.rootTilingContainer) }
        TestWindow.new(id: 3, parent: elsewhere.rootTilingContainer)
        TestWindow.new(id: 4, parent: shown.floatingWindowsContainer) // E.g. a dialog on the other Space
        tiles[0].lifeStatus = .onHiddenSpace
        assertEquals(monitors.map(\.desktop), [.shown, .shown]) // The user keeps that window on another Space
        tiles[1].lifeStatus = .onHiddenSpace
        assertEquals(monitors.map(\.desktop), [.withoutItsWindows, .shown])

        allAppsWereAsked(isScreenLocked: true)
        assertEquals(monitors.map(\.desktop), [.shown, .shown])
    }

    /// What the monitor showed when the focus left it lasts until MarSpace shows another workspace there
    @Test func testAnotherWorkspaceIsShown() {
        let container = mainMonitorInfo.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        container.spaceWhenTheFocusLeft = .macosFullscreen(of: Workspace.get(byName: "B"))
        #expect(Workspace.get(byName: "C").focusWorkspace())
        assertEquals(container.spaceWhenTheFocusLeft, .desktop)
    }
}

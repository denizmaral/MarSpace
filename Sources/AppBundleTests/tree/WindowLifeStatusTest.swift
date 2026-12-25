@testable import AppBundle
import Common
import Testing

/// A window that its app doesn't list: a native tab in the background, or a window on a macOS Space that isn't shown
@MainActor
@Suite(.serializedGlobally)
struct WindowLifeStatusTest {
    init() { setUpWorkspacesForTests() }

    /// The panel while a window is in macOS fullscreen: every workspace has its windows, the fullscreen one too. A tab in the
    /// background is a part of its window
    @Test func testThePanelShowsTheWindowsWhileAFullscreenSpaceIsShown() {
        let desktop = Workspace.get(byName: "a")
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: desktop.rootTilingContainer).lifeStatus = .onHiddenSpace }
        TestWindow.new(id: 4, parent: desktop.rootTilingContainer).lifeStatus = .backgroundTab
        TestWindow.new(id: 6, parent: desktop.floatingWindowsContainer).lifeStatus = .onHiddenSpace
        TestWindow.new(id: 7, parent: desktop.macOsNativeHiddenAppsWindowsContainer) // ⌘H
        TestWindow.new(id: 8, parent: macosPopupWindowsContainer)
        TestWindow.new(id: 9, parent: macosMinimizedWindowsContainer)
        let browser = Workspace.get(byName: "b")
        let fullscreen = TestWindow.new(id: 5, parent: browser.macOsNativeFullscreenWindowsContainer)
        _ = fullscreen.focusWindow()
        Desk.shared.takePicture()
        let shown = Desk.shared.picture.workspaces.reduce(into: [String: [OpaqueWindowId]]()) { $0[$1.name] = $1.windows.map(\.id) }
        assertEquals(shown["a"], [1, 2, 3, 6])
        assertEquals(shown["b"], [5])
    }
}

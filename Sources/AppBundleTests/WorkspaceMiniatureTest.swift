@testable import AppBundle
import AppKit
import Common
import Testing

/// The pictures of the workspaces in the panel: the windows are where they are on the screen, or will be when the
/// workspace is shown
@MainActor
@Suite(.serializedGlobally)
struct WorkspaceMiniatureTest {
    init() { setUpWorkspacesForTests() }

    /// The places of the panes in percent of the screen (the pictures round to their pixels)
    private func percent(_ miniature: WorkspaceMiniature) -> [[Int]] {
        miniature.panes.map { pane in
            [pane.rect.minX, pane.rect.minY, pane.rect.width, pane.rect.height].map { Int(($0 * 100).rounded()) }
        }
    }

    private func ids(_ miniature: WorkspaceMiniature) -> [OpaqueWindowId] { miniature.panes.map(\.windowId) }

    /// A workspace that was never shown, with weights that aren't the same: the places come from the layout
    @Test func testTilesAreWhereTheLayoutPutsThem() {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root, adaptiveWeight: 3)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        TestWindow.new(id: 2, parent: column)
        TestWindow.new(id: 3, parent: column)
        let miniature = WorkspaceMiniature(workspace)
        let places = Dictionary(uniqueKeysWithValues: zip(ids(miniature), percent(miniature)))
        assertEquals(places, [1: [0, 0, 75, 100], 2: [75, 0, 25, 50], 3: [75, 50, 25, 50]])
        assertEquals(miniature.layout, .tiling)
        assertEquals(miniature.aspectRatio, 1920.0 / 1080)
    }

    /// A scrolled strip: the columns beyond the screen are counted on their side, the picture shows the rest
    @Test func testColumnsBeyondTheScreenAreCounted() async throws {
        let workspace = try await scrollingWorkspace()
        let miniature = WorkspaceMiniature(workspace)
        assertEquals(miniature.layout, .scrolling)
        assertEquals(miniature.windowsBefore + miniature.panes.count + miniature.windowsAfter, 5)
        #expect(miniature.windowsBefore >= 1)
        #expect(miniature.windowsAfter >= 1)
        #expect(ids(miniature).contains(3)) // The focused one is on the screen
    }

    /// The picture is made by a layout that is taken back: the applied rects, the scroll offset and the parked columns
    /// are the same afterwards, and nothing was sent
    @Test func testThePictureChangesNothing() async throws {
        let workspace = try await scrollingWorkspace()
        let windows = workspace.allLeafWindowsRecursive.compactMap { $0 as? TestWindow }
        #expect(windows.contains { $0.isParkedOffTheScreen })
        let before = fingerprint(workspace)
        let sent = windows.map(\.sentFrames.count)
        _ = WorkspaceMiniature(workspace)
        assertEquals(fingerprint(workspace), before)
        assertEquals(windows.map(\.sentFrames.count), sent)
    }

    /// The floating windows are over the tiles, the last one used in front
    @Test func testFloatingWindowsAreInFront() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let first = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        let second = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        first.floatingFrameToApply = Rect(topLeftX: 480, topLeftY: 270, width: 960, height: 540)
        second.floatingFrameToApply = Rect(topLeftX: 0, topLeftY: 0, width: 960, height: 540)
        assertEquals(ids(WorkspaceMiniature(workspace)), [1, 2, 3])
        first.markAsMostRecentChild()
        let miniature = WorkspaceMiniature(workspace)
        assertEquals(ids(miniature), [1, 3, 2])
        assertEquals(percent(miniature).last, [25, 25, 50, 50])
    }

    /// Hidden in a corner, the window comes back to its place: the same one on a monitor of another size, kept on it
    @Test func testAHiddenFloatingWindowIsWhereItComesBackTo() {
        let monitor = Rect(topLeftX: 100, topLeftY: 50, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 200)
        assertEquals(unhiddenFrame(CGPoint(x: 0.25, y: 0.5), size: size, in: monitor), Rect(topLeftX: 350, topLeftY: 450, width: 400, height: 200))
        assertEquals(unhiddenFrame(CGPoint(x: 0.9, y: 0.9), size: size, in: monitor), Rect(topLeftX: 700, topLeftY: 650, width: 400, height: 200))
        assertEquals(unhiddenFrame(CGPoint(x: -0.1, y: 0), size: nil, in: monitor), Rect(topLeftX: 100, topLeftY: 50, width: 0, height: 0))
    }

    /// They are made for the panel only, and follow the windows while it's open
    @Test func testTheMiniaturesLiveAsLongAsThePanel() {
        let model = TrayMenuModel.shared
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        updateTrayText()
        #expect(model.miniatures == nil)
        model.panelWillOpen()
        assertEquals(model.miniatures?[name]?.panes.count, 1)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        updateTrayText()
        assertEquals(model.miniatures?[name]?.panes.count, 2)
        model.panelDidClose()
        #expect(model.miniatures == nil)
    }

    @Test func testVoiceOverHearsWhatThePictureShows() {
        func text(_ layout: WorkspaceLayout, _ before: Int = 0, _ after: Int = 0) -> String {
            WorkspaceMiniature(layout: layout, panes: [], windowsBefore: before, windowsAfter: after, aspectRatio: 1.6).spokenText
        }
        assertEquals(text(.tiling), "tiling")
        assertEquals(text(.scrolling, 1, 2), "scrolling, 1 window before the screen, 2 windows after the screen")
    }

    /// Five columns, the third one focused and scrolled to
    private func scrollingWorkspace() async throws -> Workspace {
        let workspace = Workspace.get(byName: name)
        _ = workspace.focusWorkspace()
        let windows = (1 ... 5).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        await parseCommand("workspace-layout scrolling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        _ = windows[2].focusWindow()
        try await workspace.layoutWorkspace()
        return workspace
    }
}

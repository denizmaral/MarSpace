@testable import AppBundle
import AppKit
import Combine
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

    /// The picture of a workspace that was never laid out shows the tiles that the layout makes of it then
    @Test(arguments: [Layout.tiles, .accordion])
    func testThePictureIsWhatTheLayoutMakes(_ layout: Layout) async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        root.layout = layout
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: root, adaptiveWeight: CGFloat(id)) }
        let panes = WorkspaceMiniature(workspace).panes
        assertEquals(panes.count, 3)
        _ = workspace.focusWorkspace()
        try await workspace.layoutWorkspace()
        for pane in panes {
            let tile = try #require(Window.get(byId: pane.windowId)?.lastAppliedLayoutPhysicalRect)
            assertEquals(pane.rect, WorkspaceMiniature.inParts(tile, of: workspace.workspaceMonitorInfo.visibleRect))
        }
    }

    /// The windows of an accordion lie over each other: the one that was used last is in front
    @Test func testTheLastUsedWindowOfAnAccordionIsInFront() {
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.layout = .accordion
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        windows[0].markAsMostRecentChild()
        assertEquals(ids(WorkspaceMiniature(workspace)), [2, 3, 1])
    }

    @Test func testAStripThatWasNeverLaidOut() async {
        let workspace = Workspace.get(byName: name)
        _ = workspace.focusWorkspace()
        let windows = (1 ... 5).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        await parseCommand("workspace-layout scrolling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        _ = windows[0].focusWindow()
        #expect(windows.allSatisfy { $0.lastAppliedLayoutPhysicalRect == nil })
        let miniature = WorkspaceMiniature(workspace)
        #expect(ids(miniature).contains(1))
        assertEquals(miniature.windowsBefore, 0)
        assertEquals(miniature.panes.count + miniature.windowsAfter, 5)
        #expect(miniature.windowsAfter >= 1)
    }

    /// On a vertical strip, the windows beyond the screen are above and below it
    @Test func testAVerticalStrip() async throws {
        let workspace = try await scrollingWorkspace(.v)
        let miniature = WorkspaceMiniature(workspace)
        assertEquals(miniature.stripOrientation, .v)
        #expect(miniature.windowsBefore >= 1)
        #expect(miniature.windowsAfter >= 1)
        assertEquals(miniature.windowsBefore + miniature.panes.count + miniature.windowsAfter, 5)
        #expect(miniature.spokenText.contains("above the screen"))
        #expect(miniature.spokenText.contains("below the screen"))
    }

    /// The numbers are about the strip: a floating window that was dragged off the screen isn't a column
    @Test func testAFloatingWindowOffTheScreenIsNotCounted() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let window = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        window.floatingFrameToApply = Rect(topLeftX: -700, topLeftY: 100, width: 600, height: 400)
        let miniature = WorkspaceMiniature(workspace)
        assertEquals(ids(miniature), [1])
        assertEquals(miniature.windowsBefore, 0)
        assertEquals(miniature.windowsAfter, 0)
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

    /// Reading a container that a workspace doesn't have creates it, as the most recent one: the focus went to the first
    /// window of the workspace after the panel was open, not to the last one used
    @Test(arguments: [true, false])
    func testThePictureLeavesTheMostRecentWindow(isFloating: Bool) {
        let workspace = Workspace.get(byName: name)
        for id in 1 ... 3 {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: isFloating ? workspace.floatingWindowsContainer : workspace.rootTilingContainer)
        }
        let before = fingerprint(workspace)
        assertEquals(workspace.toLiveFocus().windowOrNil?.windowId, 3)
        _ = WorkspaceMiniature(workspace)
        assertEquals(fingerprint(workspace), before)
        assertEquals(workspace.toLiveFocus().windowOrNil?.windowId, 3)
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

    /// What MarSpace knows of a floating window: where it was seen, where it comes back to from the corner, what the
    /// floating layout gives it
    @Test func testWhereAFloatingWindowIsWhenItIsShown() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        #expect(window.floatingFrameWhenShown == nil)
        assertEquals(WorkspaceMiniature(workspace).panes, [])

        let seen = Rect(topLeftX: 100, topLeftY: 100, width: 400, height: 200)
        window.observeFrame(seen)
        assertEquals(window.floatingFrameWhenShown, seen)

        window.placeBeforeCorner = CGPoint(x: 0.5, y: 0.5)
        assertEquals(window.floatingFrameWhenShown, Rect(topLeftX: 960, topLeftY: 540, width: 400, height: 200))
        window.lastFloatingSize = CGSize(width: 480, height: 270)
        assertEquals(window.floatingFrameWhenShown, Rect(topLeftX: 960, topLeftY: 540, width: 480, height: 270))

        let given = Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 300)
        window.floatingFrameToApply = given
        assertEquals(window.floatingFrameWhenShown, given)
    }

    /// The picture shows a hidden window where it's sent when its workspace is shown, also one that has to be kept on the
    /// monitor
    @Test(arguments: [CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.9, y: 0.95), CGPoint(x: -0.1, y: 0)])
    func testAHiddenWindowComesBackToWhereThePictureShowsIt(_ place: CGPoint) throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        window.lastFloatingSize = CGSize(width: 400, height: 200)
        window.placeBeforeCorner = place
        let shown = try #require(window.floatingFrameWhenShown)
        window.unhideFromCorner()
        assertEquals(window.sentFrames.last?.topLeft, shown.topLeftCorner)
        assertEquals(window.isHiddenInCorner, false)
        let monitor = workspace.workspaceMonitorInfo.rect
        #expect(shown.minX >= monitor.minX && shown.maxX <= monitor.maxX && shown.minY >= monitor.minY && shown.maxY <= monitor.maxY)
    }

    /// The places are the pixels of the picture: a pixel of the screen more or less is the same picture
    @Test func testThePlacesAreRoundedToThePixelsOfThePicture() {
        let screen = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        func parts(_ x: CGFloat) -> CGRect { WorkspaceMiniature.inParts(Rect(topLeftX: x, topLeftY: 0, width: 960, height: 1080), of: screen) }
        assertEquals(parts(480), CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        assertEquals(parts(481), parts(480))
        #expect(parts(500) != parts(480))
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

    /// The panel is drawn again only for a picture that changed
    @Test func testTheSamePicturesAreNotPublished() {
        let model = TrayMenuModel.shared
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        updateTrayText()
        model.panelWillOpen()
        defer { model.panelDidClose() }
        var published = 0
        let subscription = model.$miniatures.dropFirst().sink { _ in published += 1 }
        defer { subscription.cancel() }
        updateTrayText()
        assertEquals(published, 0)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        updateTrayText()
        assertEquals(published, 1)
    }

    @Test func testVoiceOverHearsWhatThePictureShows() {
        func text(_ layout: WorkspaceLayout, _ before: Int = 0, _ after: Int = 0) -> String {
            WorkspaceMiniature(layout: layout, panes: [], windowsBefore: before, windowsAfter: after, aspectRatio: 1.6).spokenText
        }
        assertEquals(text(.tiling), "tiling")
        assertEquals(text(.scrolling, 1, 2), "scrolling, 1 window to the left of the screen, 2 windows to the right of the screen")
    }

    /// Five columns, the third one focused and scrolled to
    private func scrollingWorkspace(_ orientation: Orientation = .h) async throws -> Workspace {
        let workspace = Workspace.get(byName: name)
        _ = workspace.focusWorkspace()
        let windows = (1 ... 5).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        await parseCommand("workspace-layout scrolling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        workspace.rootTilingContainer.changeOrientation(orientation)
        _ = windows[2].focusWindow()
        try await workspace.layoutWorkspace()
        return workspace
    }
}

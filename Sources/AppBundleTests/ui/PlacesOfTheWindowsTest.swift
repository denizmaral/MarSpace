@testable import AppBundle
import AppKit
import Common
import Testing

/// Where the windows are in a picture of a workspace: where they are on the screen, or will be when the workspace is shown
@MainActor
@Suite(.serializedGlobally)
struct PlacesOfTheWindowsTest {
    init() { setUpWorkspacesForTests() }

    private static let pixels = CGSize(width: 192, height: 108)

    /// In percent of the screen
    private func percent(_ workspace: Workspace) -> [OpaqueWindowId: [Int]] {
        workspace.placesOfTheWindows(pixels: CGSize(width: 1000, height: 1000)).mapValues { place in
            [place.minX, place.minY, place.width, place.height].map { Int(($0 * 100).rounded()) }
        }
    }

    /// h[1, v[2, 3]], with weights that aren't the same
    @discardableResult
    private func buildTree(in workspace: Workspace) -> [TestWindow] {
        let root = workspace.rootTilingContainer
        let first = TestWindow.new(id: 1, parent: root, adaptiveWeight: 3)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        return [first, TestWindow.new(id: 2, parent: column), TestWindow.new(id: 3, parent: column)]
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

    /// A workspace that was never shown
    @Test func testTilesAreWhereTheLayoutPutsThem() {
        let workspace = Workspace.get(byName: name)
        buildTree(in: workspace)
        assertEquals(percent(workspace), [1: [0, 0, 75, 100], 2: [75, 0, 25, 50], 3: [75, 50, 25, 50]])
    }

    @Test(arguments: [Layout.tiles, .accordion])
    func testThePlacesAreWhatTheLayoutMakesLater(_ layout: Layout) async throws {
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer
        root.layout = layout
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId($0), parent: root, adaptiveWeight: CGFloat($0)) }
        let places = workspace.placesOfTheWindows(pixels: Self.pixels)
        _ = workspace.focusWorkspace()
        try await workspace.layoutWorkspace()
        let screen = workspace.workspaceMonitorInfo.visibleRect
        for window in windows {
            let tile = try #require(window.lastAppliedLayoutPhysicalRect)
            let place = try #require(places[window.windowId])
            #expect(abs(place.minX * screen.width - (tile.minX - screen.minX)) <= screen.width / Self.pixels.width)
            #expect(abs(place.width * screen.width - tile.width) <= screen.width / Self.pixels.width)
        }
    }

    /// The columns that are off the screen are at their place on the strip, beyond its edges
    @Test func testColumnsOffTheScreen() async throws {
        let workspace = try await scrollingWorkspace()
        let places = workspace.placesOfTheWindows(pixels: Self.pixels)
        let lefts = (1 ... 5).compactMap { places[OpaqueWindowId($0)]?.minX }
        assertEquals(lefts.count, 5)
        assertEquals(lefts, lefts.sorted())
        #expect(lefts[0] < 0)
        #expect(lefts[2] >= 0 && lefts[2] < 1) // The focused one is on the screen
        #expect(lefts[4] >= 1)
    }

    @Test func testFloatingWindows() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        let unseen = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        let screen = workspace.workspaceMonitorInfo.visibleRect
        floating.floatingFrameToApply = FloatingFrame(
            Rect(topLeftX: screen.minX + screen.width / 4, topLeftY: screen.minY + screen.height / 4, width: screen.width / 2, height: screen.height / 2),
            on: screen,
        )
        #expect(unseen.floatingFrameWhenShown == nil)
        assertEquals(percent(workspace), [1: [0, 0, 100, 100], 2: [25, 25, 50, 50]])
    }

    @Test func testAWindowInMacosFullscreenFillsTheScreen() {
        let workspace = Workspace.get(byName: name)
        TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer)
        assertEquals(percent(workspace), [1: [0, 0, 100, 100]])
    }

    /// While the Space of a window in macOS fullscreen is shown, no app lists the windows of the desktop. The containers whose
    /// windows are all hidden are dead for the layout since the last normalization
    @Test func testWindowsOnAHiddenSpaceAreWhereTheyWereSeen() {
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        let workspace = Workspace.get(byName: name)
        let windows = buildTree(in: workspace)
        workspace.normalizeContainers()
        let before = percent(workspace)
        assertEquals(before.count, 3)
        for hidden in [Array(windows[1...]), windows] {
            for window in hidden { window.lifeStatus = .onHiddenSpace }
            workspace.normalizeContainers()
            assertEquals(percent(workspace), before)
            assertEquals(hidden.map(\.lifeStatus), hidden.map { _ in .onHiddenSpace })
        }
    }

    /// The layout leaves the window alone that the user resizes
    @Test func testTheWindowUnderTheMouseHasItsPlace() {
        let workspace = Workspace.get(byName: name)
        buildTree(in: workspace)
        let before = percent(workspace)
        currentlyManipulatedWithMouseWindowId = 1
        assertEquals(percent(workspace), before)
        assertEquals(currentlyManipulatedWithMouseWindowId, 1)
    }

    /// The applied rects, the scroll offset, the parked columns, the most recent windows and the life statuses are the same
    /// afterwards, and nothing was sent
    @Test func testAPictureChangesNothing() async throws {
        let workspace = try await scrollingWorkspace()
        let windows = workspace.allLeafWindowsRecursive.compactMap { $0 as? TestWindow }
        #expect(windows.contains { $0.isParkedOffTheScreen })
        windows[0].lifeStatus = .onHiddenSpace
        let before = fingerprint(workspace)
        let sent = windows.map(\.sentFrames.count)
        _ = workspace.placesOfTheWindows(pixels: Self.pixels)
        assertEquals(fingerprint(workspace), before)
        assertEquals(windows.map(\.sentFrames.count), sent)
    }

    /// Reading a container that a workspace doesn't have creates it, as the most recent one: the focus went to the first window
    /// of the workspace afterwards, not to the last one used
    @Test(arguments: [true, false])
    func testAPictureLeavesTheMostRecentWindow(isFloating: Bool) {
        let workspace = Workspace.get(byName: name)
        for id in 1 ... 3 {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: isFloating ? workspace.floatingWindowsContainer : workspace.rootTilingContainer)
        }
        let before = fingerprint(workspace)
        _ = workspace.placesOfTheWindows(pixels: Self.pixels)
        assertEquals(fingerprint(workspace), before)
        assertEquals(workspace.toLiveFocus().windowOrNil?.windowId, 3)
    }

    /// What MarSpace knows of a floating window: where it was seen, where it comes back to from the corner, what the floating
    /// layout gives it
    @Test func testWhereAFloatingWindowIsWhenItIsShown() {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: name).floatingWindowsContainer)
        let seen = Rect(topLeftX: 100, topLeftY: 100, width: 400, height: 200)
        window.observeFrame(seen)
        assertEquals(window.floatingFrameWhenShown, seen)
        window.placeBeforeCorner = CGPoint(x: 0.5, y: 0.5)
        assertEquals(window.floatingFrameWhenShown, Rect(topLeftX: 960, topLeftY: 540, width: 400, height: 200))
        window.lastFloatingSize = CGSize(width: 480, height: 270)
        assertEquals(window.floatingFrameWhenShown, Rect(topLeftX: 960, topLeftY: 540, width: 480, height: 270))
        let given = Rect(topLeftX: 10, topLeftY: 20, width: 300, height: 300)
        window.floatingFrameToApply = FloatingFrame(given, on: Workspace.get(byName: name).workspaceMonitorInfo.visibleRect)
        assertEquals(window.floatingFrameWhenShown, given)
    }

    /// A hidden window goes where the picture shows it, also one that has to be kept on the monitor
    @Test(arguments: [CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.9, y: 0.95), CGPoint(x: -0.1, y: 0)])
    func testAHiddenWindowComesBackToItsPlace(_ place: CGPoint) throws {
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

    /// A window that was never measured as a floating one, at the right edge: the picture and the window are kept on the monitor by the
    /// same size
    @Test func testAHiddenWindowWithoutAFloatingSize() throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        window.observeFrame(Rect(topLeftX: 0, topLeftY: 0, width: 400, height: 200))
        window.placeBeforeCorner = CGPoint(x: 0.95, y: 0.5)
        let shown = try #require(window.floatingFrameWhenShown)
        assertEquals(shown.maxX, workspace.workspaceMonitorInfo.rect.maxX)
        window.unhideFromCorner()
        assertEquals(window.sentFrames.last?.topLeft, shown.topLeftCorner)
    }

    /// A window that moves by less than a pixel of the picture is no change of it
    @Test func testThePlacesAreRoundedToThePixelsOfThePicture() {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let screen = workspace.workspaceMonitorInfo.visibleRect
        func place(_ x: CGFloat) -> CGRect? {
            window.floatingFrameToApply = FloatingFrame(Rect(topLeftX: screen.minX + x, topLeftY: screen.minY, width: 960, height: 540), on: screen)
            return workspace.placesOfTheWindows(pixels: Self.pixels)[1]
        }
        assertEquals(place(480), place(481))
        #expect(place(480) != place(500))
    }
}

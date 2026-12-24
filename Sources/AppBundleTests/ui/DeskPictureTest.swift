@testable import AppBundle
import AppKit
import Common
import Observation
import Synchronization
import Testing

/// What the UI knows of the workspaces. The places of the windows are in `PlacesOfTheWindowsTest`
@MainActor
@Suite(.serializedGlobally)
struct DeskPictureTest {
    private let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
    }

    private var pictured: WorkspacePicture? { Desk.shared.picture.workspaces.first { $0.name == workspace.name } }

    private static let pixels = CGSize(width: 54, height: 32)

    /// The last used window is in front of all others, a floating one in front of the other tiles. The windows themselves stay in
    /// the order of the layout: the icons of the menu bar item don't change their places with the focus
    @Test func testWhichWindowsAreInFront() {
        let tiles = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        let floating = TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer)
        _ = floating.focusWindow()
        _ = tiles[1].focusWindow()
        _ = tiles[0].focusWindow()
        Desk.shared.takePicture()
        assertEquals(pictured?.frontToBack, [1, 4, 2, 3])
        assertEquals(pictured?.windows.map(\.id), [1, 2, 3, 4])
        _ = floating.focusWindow()
        Desk.shared.takePicture()
        assertEquals(pictured?.frontToBack, [4, 1, 2, 3])
        assertEquals(pictured?.windows.map(\.id), [1, 2, 3, 4])
    }

    /// Nobody pays for the places while no map is shown
    @Test func testThePlacesAreThereWhileSomebodyWatches() {
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        #expect(pictured?.places == nil)
        do {
            let watch = Desk.shared.watch(.focused, pixels: Self.pixels)
            assertEquals(pictured?.places, [1: CGRect(x: 0, y: 0, width: 1, height: 1)]) // At once, not after the next session
            withExtendedLifetime(watch) {}
        }
        Desk.shared.takePicture()
        #expect(pictured?.places == nil)
    }

    /// A slider of the gaps moves the windows of the map at once. The real ones follow once the settings are applied, and until then the
    /// layout has the old gaps
    @Test func testTheMapTriesGaps() {
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let watch = Desk.shared.watch(.focused, pixels: CGSize(width: 40, height: 20)) // Three quarters are whole pixels
        assertEquals(pictured?.places?[2]?.minX, 0.5)
        var gaps = Gaps.zero
        gaps.inner.horizontal = 960
        Desk.shared.layOut(with: gaps, for: watch)
        assertEquals(pictured?.places?[2]?.minX, 0.75)
        assertEquals(config.gaps, .zero)
        Desk.shared.takePicture() // A session in between doesn't take them back
        assertEquals(pictured?.places?[2]?.minX, 0.75)
        withExtendedLifetime(watch) {}
    }

    /// Nobody sees a gap on an empty workspace
    @Test func testTheLookIsSeenOnAWorkspaceWithWindows() {
        let (one, two) = (Workspace.get(byName: "b"), Workspace.get(byName: "c"))
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.workspaceOfTheLook?.name, "a") // Better than none
        TestWindow.new(id: 1, parent: one.rootTilingContainer)
        TestWindow.new(id: 2, parent: two.rootTilingContainer)
        TestWindow.new(id: 3, parent: two.rootTilingContainer)
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.workspaceOfTheLook?.name, "c")
        TestWindow.new(id: 4, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.workspaceOfTheLook?.name, "a")
    }

    /// The map of the window shows all workspaces, the menu bar item only the focused one. As long as both watch, the picture serves both
    @Test func testThePlacesOfAllWorkspacesForAMapOfThem() {
        let other = Workspace.get(byName: "b")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: other.rootTilingContainer)
        TestWindow.new(id: 3, parent: other.rootTilingContainer)
        func placesOfTheOther() -> [OpaqueWindowId: CGRect]? { Desk.shared.picture.workspaces.first { $0.name == "b" }?.places }
        let item = Desk.shared.watch(.focused, pixels: Self.pixels)
        #expect(placesOfTheOther() == nil)
        do {
            // Its workspaces are larger: a quarter of the width isn't rounded to the pixels of the item
            let map = Desk.shared.watch(.all, pixels: CGSize(width: 3000, height: 100))
            assertEquals(placesOfTheOther(), [2: CGRect(x: 0, y: 0, width: 0.5, height: 1), 3: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)])
            #expect(pictured?.places != nil)
            assertEquals(Desk.shared.picture.workspaces.first { $0.name == "b" }?.frontToBack.count, 2)
            TestWindow.new(id: 4, parent: other.rootTilingContainer)
            TestWindow.new(id: 5, parent: other.rootTilingContainer)
            Desk.shared.takePicture()
            assertEquals(placesOfTheOther()?[3], CGRect(x: 0.25, y: 0, width: 0.25, height: 1))
            withExtendedLifetime(map) {}
        }
        Desk.shared.takePicture()
        #expect(placesOfTheOther() == nil)
        #expect(pictured?.places != nil)
        withExtendedLifetime(item) {}
    }

    /// What a map draws of a monitor, and the layout that a workspace is asked for
    @Test func testTheMonitorsAndTheLayouts() {
        let monitor = workspace.workspaceMonitorInfo
        workspace.rootTilingContainer.layout = .scrolling
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.monitors, [MonitorPicture(name: monitor.name, position: monitor.position, size: monitor.visibleRect.size)])
        assertEquals(pictured?.layout, .scrolling)
    }

    /// The frames of floating windows are read by the layout, after the picture was taken
    @Test func testAFloatingWindowThatTheLayoutFoundSomewhereElse() {
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let screen = workspace.workspaceMonitorInfo.visibleRect
        func rect(x: CGFloat) -> Rect { Rect(topLeftX: screen.minX + x * screen.width, topLeftY: screen.minY, width: screen.width / 2, height: screen.height) }
        window.observeFrame(rect(x: 0))
        let watch = Desk.shared.watch(.focused, pixels: Self.pixels)
        assertEquals(pictured?.places?[1]?.minX, 0)
        window.observeFrame(rect(x: 0.5))
        Desk.shared.layoutDidFinish()
        assertEquals(pictured?.places?[1]?.minX, 0.5)
        withExtendedLifetime(watch) {}
    }

    /// A session after which everything looks the same draws nothing
    @Test func testAnEqualPictureIsNotPublished() {
        let published = Mutex(0)
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        withObservationTracking { _ = Desk.shared.picture } onChange: { published.withLock { $0 += 1 } }
        Desk.shared.takePicture()
        assertEquals(published.withLock(\.self), 0)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        assertEquals(published.withLock(\.self), 1)
    }

    @Test func testTheDeskAsText() {
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.text, "a")
        window.isFullscreen = true
        Desk.shared.takePicture()
        assertEquals(Desk.shared.picture.text, "[a]") // The fullscreen of MarSpace

        let monitors = [MonitorPicture(name: "Left"), MonitorPicture(name: "Right")]
        let left = WorkspacePicture(name: "1", isVisible: true, isEffectivelyEmpty: true)
        let right = WorkspacePicture(name: "T", monitorIndex: 1, isFocused: true, isVisible: true, isEffectivelyEmpty: true)
        let hidden = WorkspacePicture(name: "X", isEffectivelyEmpty: false)
        let picture = DeskPicture(mode: "R", monitors: monitors, workspaces: [left, right, hidden])
        assertEquals(picture.text, "(R) 1 │ *T")
        assertEquals(picture.workspaces.map(picture.nameOfMonitor(showing:)), ["Left", "Right", nil])
        #expect(DeskPicture(monitors: [monitors[0]], workspaces: [left]).nameOfMonitor(showing: left) == nil) // Nothing to tell apart
    }
}

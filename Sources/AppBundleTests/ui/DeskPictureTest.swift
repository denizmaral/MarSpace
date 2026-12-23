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
            let watch = Desk.shared.watchFocusedWorkspace(pixels: Self.pixels)
            assertEquals(pictured?.places, [1: CGRect(x: 0, y: 0, width: 1, height: 1)]) // At once, not after the next session
            withExtendedLifetime(watch) {}
        }
        Desk.shared.takePicture()
        #expect(pictured?.places == nil)
    }

    /// The frames of floating windows are read by the layout, after the picture was taken
    @Test func testAFloatingWindowThatTheLayoutFoundSomewhereElse() {
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let screen = workspace.workspaceMonitorInfo.visibleRect
        func rect(x: CGFloat) -> Rect { Rect(topLeftX: screen.minX + x * screen.width, topLeftY: screen.minY, width: screen.width / 2, height: screen.height) }
        window.observeFrame(rect(x: 0))
        let watch = Desk.shared.watchFocusedWorkspace(pixels: Self.pixels)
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

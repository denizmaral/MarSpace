@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// Columns that keep their lengths and leave a part of the screen empty (`Config.columnsFillTheScreen` off), and the focused column in the middle of the
/// screen. The screen is 1920x1080 (the layout height is 1079), no gaps unless a test has some
@MainActor
@Suite(.serializedGlobally)
struct ColumnsAndEmptySpaceTest {
    private let workspace: Workspace
    private var root: TilingContainer { workspace.rootTilingContainer }

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "here")
        #expect(workspace.focusWorkspace())
        root.layout = .scrolling
        config.columnsFillTheScreen = false
    }

    /// The first one has the focus
    private func columns(_ shares: CGFloat...) -> [TestWindow] {
        let windows = shares.enumerated().map { TestWindow.new(id: OpaqueWindowId(UInt64($0.offset + 1)), parent: root, adaptiveWeight: $0.element * 2) }
        #expect(windows[0].focusWindow())
        return windows
    }

    /// From where to where a column is on the screen, without the ones that wait in a corner
    private func places(_ windows: [TestWindow]) -> [[CGFloat]?] {
        windows.map { $0.isParkedOffTheScreen ? nil : $0.axRectForTest.map { [$0.minX.rounded(), $0.maxX.rounded()] } }
    }

    // MARK: Not filled

    @Test func testColumnsKeepTheirLengths() async throws {
        let windows = columns(0.5, 0.25)
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[0, 960], [960, 1440]])
        #expect(windows[1].focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[0, 960], [960, 1440]])
    }

    /// "None around a single window": there is an empty part around it, and it doesn't jump when the second one opens
    @Test func testASingleColumnKeepsItsGaps() async throws {
        config.gaps = Gaps(inner: .init(vertical: 10, horizontal: 10), outer: .init(left: 20, bottom: 20, top: 20, right: 20), noneAroundSingleWindow: true)
        let first = columns(0.5)[0]
        try await workspace.layoutWorkspace()
        let alone = first.axRectForTest
        assertEquals(alone, Rect(topLeftX: 20, topLeftY: 20, width: 935, height: 1039))
        TestWindow.new(id: 2, parent: root)
        try await workspace.layoutWorkspace()
        assertEquals(first.axRectForTest, alone)
        config.columnsFillTheScreen = true
        Window.get(byId: 2)?.unbindFromParent()
        try await workspace.layoutWorkspace()
        assertEquals(first.axRectForTest, Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1079))
    }

    // MARK: In the middle

    @Test func testTheFocusedColumnIsInTheMiddle() async throws {
        config.centersFocusedColumn = true
        let windows = columns(0.5, 0.5, 0.5)
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[480, 1440], [1440, 2400], nil])
        #expect(windows[1].focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[-480, 480], [480, 1440], [1440, 2400]])
        #expect(windows[2].focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [nil, [-480, 480], [480, 1440]])
    }

    /// The columns fill the screen: at the ends of the strip nothing is left empty for the middle
    @Test func testTheEndsStayAtTheEdgesWhereColumnsFillTheScreen() async throws {
        (config.centersFocusedColumn, config.columnsFillTheScreen) = (true, true)
        let windows = columns(0.5, 0.5, 0.5)
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[0, 960], [960, 1920], nil])
        #expect(windows[1].focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[-480, 480], [480, 1440], [1440, 2400]])
        #expect(windows[2].focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [nil, [0, 960], [960, 1920]])
    }

    /// The setting is turned off again: whole, and the screen moves only as far as needed
    @Test func testBackToTheNearest() async throws {
        config.centersFocusedColumn = true
        let windows = columns(0.5, 0.5, 0.5)
        try await workspace.layoutWorkspace()
        config.centersFocusedColumn = false
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[0, 960], [960, 1920], nil])
    }

    @Test func testAStripFromTheTopToTheBottom() async throws {
        config.centersFocusedColumn = true
        root.changeOrientation(.v)
        let window = TestWindow.new(id: 1, parent: root)
        #expect(window.focusWindow())
        try await workspace.layoutWorkspace()
        assertEquals(window.axRectForTest, Rect(topLeftX: 0, topLeftY: 1079.0 / 4, width: 1920, height: 1079.0 / 2))
    }

    /// What is computed before a layout (new windows, `resize`) agrees with it
    @Test(arguments: [false, true], [false, true]) func testTheEstimateIsWhatTheLayoutDoes(centers: Bool, fills: Bool) async throws {
        (config.centersFocusedColumn, config.columnsFillTheScreen) = (centers, fills)
        let windows = columns(0.25, 0.5, 0.75)
        #expect(windows[1].focusWindow())
        try await workspace.layoutWorkspace()
        for window in windows { assertEquals(window.estimatedTilingRect(), window.lastAppliedLayoutPhysicalRect) }
    }

    /// What the focus costs the apps on its way through five half columns and back (8 changes): the frames that they get, and how many of them have another size
    /// than before. A window that only moves is cheap, a new size makes its app draw all of it. Beside another monitor the columns that are cut there are
    /// squeezed, and in the middle of the screen there are more of them
    @Test(arguments: [
        (centers: false, isBesideAMonitor: false, frames: 18, resized: 0),
        (centers: true, isBesideAMonitor: false, frames: 28, resized: 0),
        (centers: false, isBesideAMonitor: true, frames: 18, resized: 0),
        (centers: true, isBesideAMonitor: true, frames: 28, resized: 14),
    ])
    func testWhatAFocusChangeCosts(_ way: (centers: Bool, isBesideAMonitor: Bool, frames: Int, resized: Int)) async throws {
        if way.isBesideAMonitor {
            setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080), Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)])
            gcMonitors()
        }
        config.centersFocusedColumn = way.centers
        let windows = columns(0.5, 0.5, 0.5, 0.5, 0.5)
        try await workspace.layoutWorkspace()
        let sentBefore = windows.map(\.sentFrames.count)
        for window in windows.dropFirst() + windows.dropLast().reversed() {
            #expect(window.focusWindow())
            try await workspace.layoutWorkspace()
        }
        var (frames, resized) = (0, 0)
        for (window, before) in zip(windows, sentBefore) {
            let sizes = window.sentFrames.dropFirst(before - 1).map(\.size) // With the one that it had
            frames += sizes.count - 1
            resized += zip(sizes, sizes.dropFirst()).count { $0 != $1 }
        }
        assertEquals([frames, resized], [way.frames, way.resized])
    }

    /// Both settings reach the engine, and nothing changes for who didn't touch them
    @Test func testTheSettings() {
        var settings = Settings.defaults
        #expect(settings.compile().config.columnsFillTheScreen)
        #expect(!settings.compile().config.centersFocusedColumn)
        settings.general.columnsFillTheScreen = false
        #expect(!settings.compile().config.columnsFillTheScreen)
        #expect(!settings.compile().config.centersFocusedColumn)
        settings.general.centersFocusedColumn = true
        #expect(settings.compile().config.centersFocusedColumn)
    }

    // MARK: The strip

    private func strip(_ lengths: [CGFloat], gap: CGFloat = 0, fills: Bool) -> ScrollingStrip {
        ScrollingStrip(lengths: lengths, screen: 1920, gap: gap, centersFocusedColumn: true, fillsTheScreen: fills)
    }

    @Test func testTheOffsetOfTheMiddle() {
        // Half a gap on each side of a column: its tile is in the middle of the screen, without them
        let withGaps = strip([970, 970], gap: 20, fills: false)
        let offset = withGaps.offset(showing: 0, from: 0)
        assertEquals(withGaps.placements(offset: offset, isStartEdgeFree: true, isEndEdgeFree: true)[0], .tile(start: 485, length: 950))
        // As long as the screen
        assertEquals(strip([960, 1920, 960], fills: true).offset(showing: 1, from: 0), 960)
        // One that is alone and fills the screen
        assertEquals(strip([1920], fills: true).offset(showing: 0, from: 300), 0)
        assertEquals(strip([960], fills: true).offset(showing: 0, from: 300), 0)
        assertEquals(strip([960], fills: false).offset(showing: 0, from: 300), -480)
    }

    /// Another monitor is behind the edge: what is cut there is squeezed, on whichever side
    @Test func testCutColumnsBesideAnotherMonitor() {
        let strip = strip([960, 960, 960], fills: false)
        let offset = strip.offset(showing: 1, from: 0)
        assertEquals(
            strip.placements(offset: offset, isStartEdgeFree: false, isEndEdgeFree: true),
            [.tile(start: 0, length: 480), .tile(start: 480, length: 960), .tile(start: 1440, length: 960)],
        )
        assertEquals(
            strip.placements(offset: offset, isStartEdgeFree: false, isEndEdgeFree: false),
            [.tile(start: 0, length: 480), .tile(start: 480, length: 960), .tile(start: 1440, length: 480)],
        )
    }

    // MARK: A window that is dragged to the empty part

    @Test func testADropOnTheEmptyPart() async throws {
        let windows = columns(0.25, 0.25)
        try await workspace.layoutWorkspace()
        let empty = CGPoint(x: 1500, y: 500)
        assertEquals(WindowDrop.at(empty, dragging: windows[0], isRearranging: true), .beside(windows[1], .right))
        assertEquals(WindowDrop.beside(windows[1], .right).tiles(of: windows[0]).map(\.minX), [480]) // The preview
        assertEquals(places(windows), [[0, 480], [480, 960]])
        assertEquals(WindowDrop.at(empty, dragging: windows[1], isRearranging: true), nil) // It's there already
        assertEquals(WindowDrop.at(empty, dragging: windows[0], isRearranging: false), nil) // Nobody to swap with

        config.centersFocusedColumn = true
        try await workspace.layoutWorkspace()
        assertEquals(places(windows), [[720, 1200], [1200, 1680]])
        assertEquals(WindowDrop.at(CGPoint(x: 100, y: 500), dragging: windows[1], isRearranging: true), .beside(windows[0], .left))
        assertEquals(WindowDrop.at(CGPoint(x: 1800, y: 500), dragging: windows[0], isRearranging: true), .beside(windows[1], .right))
    }

    /// `h[1, v[2, 3]]`: a window of the last column leaves it for a column of its own
    @Test func testAWindowOfTheLastColumnGetsAColumnOfItsOwn() async throws {
        _ = columns(0.25)
        let stack = TilingContainer.newVTiles(parent: root, adaptiveWeight: 0.5, index: INDEX_BIND_LAST)
        let windows = [2, 3].map { TestWindow.new(id: $0, parent: stack) }
        try await workspace.layoutWorkspace()
        let drop = WindowDrop.at(CGPoint(x: 1500, y: 500), dragging: windows[0], isRearranging: true)
        assertEquals(drop, .beside(windows[1], .right))
        drop?.apply(to: windows[0])
        try await workspace.layoutWorkspace()
        assertEquals(places([windows[1], windows[0]]), [[480, 960], [960, 1920]])
    }

    /// Where the columns fill the screen there is no empty part, and a drop beside them (the gap at the edge) goes back as before
    @Test func testTheGapAtTheEdgeIsNoEmptyPart() async throws {
        config.columnsFillTheScreen = true
        config.gaps = Gaps(inner: .init(vertical: 10, horizontal: 10), outer: .init(left: 20, bottom: 20, top: 20, right: 20))
        let windows = columns(0.5, 0.5)
        try await workspace.layoutWorkspace()
        assertEquals(WindowDrop.at(CGPoint(x: 5, y: 500), dragging: windows[1], isRearranging: true), nil)
    }
}

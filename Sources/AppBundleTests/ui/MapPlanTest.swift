@testable import AppBundle
import AppKit
import Common
import Testing

/// Where the workspaces stand on the map of the window. A value from a value: no window, no screen
@MainActor
struct MapPlanTest {
    private static let laptop = CGSize(width: 1728, height: 1079)
    private static let display = CGSize(width: 2560, height: 1415)

    /// - Parameter workspaces: of each monitor, how many have windows (the first one is shown)
    private func desk(_ monitors: [CGSize], _ workspaces: [Int], empty: Int = 0) -> DeskPicture {
        DeskPicture(
            monitors: monitors.enumerated().map { index, size in
                MonitorPicture(name: "Monitor \(index)", position: MonitorPosition(topLeftCorner: CGPoint(x: index * 5000, y: 0)), size: size)
            },
            workspaces: workspaces.enumerated().flatMap { monitor, count in
                (0 ..< count).map { WorkspacePicture(name: "\(monitor)-\($0)", monitorIndex: monitor, isVisible: $0 == 0, isEffectivelyEmpty: false) }
            } + (0 ..< empty).map { WorkspacePicture(name: "empty-\($0)", isEffectivelyEmpty: true) },
        )
    }

    /// The smallest window, the usual one, and a large one
    private nonisolated static let areas = [CGRect(x: 40, y: 60, width: 960, height: 600), CGRect(x: 40, y: 60, width: 1200, height: 760), CGRect(x: 60, y: 60, width: 2400, height: 1200)]

    /// Where a window can be dropped
    @Test func testEveryPointNearAWorkspaceIsOne() {
        for (count, empty) in [(1, 0), (8, 6), (36, 20)] {
            let plan = MapPlan(desk([Self.display], [count], empty: empty), on: .window(.zero, area: Self.areas[1]))
            for (name, screen) in plan.screens {
                for point in [
                    CGPoint(x: screen.midX, y: screen.midY), CGPoint(x: screen.minX + 1, y: screen.minY + 1), CGPoint(x: screen.maxX - 1, y: screen.maxY - 1),
                ] { assertEquals(plan.workspace(at: point), name) }
                #expect(plan.workspace(at: CGPoint(x: screen.maxX + 2, y: screen.midY)) != nil) // Between two of them
                if MapPlan.hasLabel(screen.width) { assertEquals(plan.workspace(at: CGPoint(x: screen.midX, y: screen.maxY + plan.label - 1)), name) }
            }
            #expect(plan.workspace(at: CGPoint(x: -100, y: -100)) == nil)
        }
    }

    /// Whichever workspace goes there from another one: with more columns the whole map gets a little smaller. All is there, and nothing goes over the edge
    @Test func testTheMonitorUnderTheMouseStaysThere() throws {
        for area in Self.areas {
            for (first, second) in [(1, 1), (1, 5), (2, 5), (3, 4), (4, 1), (5, 5)] {
                for empty in [0, 6, 30] {
                    try eachWorkspaceGoes(on: .window(.zero, area: area), where: { _ in true }, desk([Self.laptop, Self.display], [first, second], empty: empty)) { before, after in
                        #expect(abs(before.top - after.top) < 0.01, "\(first) \(second) \(empty) in \(area)")
                        for screen in after.plan.screens.values { #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(screen)) }
                    }
                }
            }
        }
    }

    /// Where there is no room left for more, it moves a little
    @Test func testTheMonitorUnderTheMouseStaysUnderItOnACrowdedMap() throws {
        for area in Self.areas {
            for workspaces in [[9, 3], [3, 9], [20, 20], [36, 1], [4, 2, 5]] {
                let picture = desk([Self.laptop, Self.display, Self.laptop].dropLast(3 - workspaces.count), workspaces, empty: 30)
                try eachWorkspaceGoes(on: .window(.zero, area: area), where: { _ in true }, picture) { before, after in
                    for part in [0.1, 0.5, 0.9] {
                        for heights in before.plan.heights.values where heights.lowerBound == before.top {
                            let point = CGPoint(x: 0, y: before.top + (heights.upperBound - heights.lowerBound) * part)
                            assertEquals(after.plan.monitor(at: point), before.plan.monitor(at: point), additionalMsg: "\(workspaces) in \(area)")
                        }
                    }
                }
            }
        }
    }

    /// The other monitors too: the panel gets no smaller
    @Test func testTheMonitorsStayWhereTheyAreInThePanel() throws {
        for workspaces in [[1, 1], [4, 1], [1, 4], [7, 3], [4, 4, 4]] {
            try eachWorkspaceGoes(on: .panel(width: 400), where: \.isListed, desk(workspaces.map { _ in Self.laptop }, workspaces)) { before, after in
                assertEquals(after.top, before.top)
                #expect(after.plan.size.height >= before.plan.size.height)
            }
        }
    }

    private typealias Map = (plan: MapPlan, top: CGFloat)

    /// Each one to each other monitor
    /// - Parameter check: the map before and after, with the top of the monitor that gets it
    private func eachWorkspaceGoes(on stage: MapStage, where isOnTheMap: (WorkspacePicture) -> Bool, _ picture: DeskPicture, _ check: (Map, Map) -> Void) throws {
        let before = MapPlan(picture, on: stage)
        for (held, workspace) in picture.workspaces.enumerated() where !workspace.isEffectivelyEmpty {
            for (target, monitor) in picture.monitors.enumerated() where target != workspace.monitorIndex {
                var after = picture // As ``Monitor/takeWorkspace(_:)`` leaves it: its old monitor shows another one, or a new one
                for index in after.workspaces.indices where after.workspaces[index].monitorIndex == target { after.workspaces[index].isVisible = false }
                (after.workspaces[held].monitorIndex, after.workspaces[held].isVisible) = (target, true)
                if after.workspace(shownOnMonitor: workspace.monitorIndex) == nil {
                    let next = after.workspaces.firstIndex { $0.monitorIndex == workspace.monitorIndex && !$0.isEffectivelyEmpty }
                    if let next { after.workspaces[next].isVisible = true } else {
                        after.workspaces.append(WorkspacePicture(name: "new", monitorIndex: workspace.monitorIndex, isVisible: true, isEffectivelyEmpty: true))
                    }
                }
                let plan = before.rearranged(for: after, keeping: monitor.position)
                assertEquals(Set(plan.screens.keys), Set(after.workspaces.filter(isOnTheMap).map(\.name)))
                check(
                    (before, try #require(before.heights[monitor.position]).lowerBound), (plan, try #require(plan.heights[monitor.position]).lowerBound),
                )
            }
        }
    }

    @Test func testAllWorkspacesAreThereAndNoneCoversAnother() {
        for (monitors, workspaces, empty) in [
            ([Self.laptop], [1], 0), ([Self.laptop], [1], 35), ([Self.laptop], [8], 6), ([Self.laptop], [36], 0), ([Self.laptop], [80], 20),
            ([Self.laptop, Self.display], [3, 9], 12), ([Self.display, Self.laptop, Self.laptop], [12, 1, 6], 3),
            ([CGSize(width: 1080, height: 1895), Self.laptop], [5, 5], 4), // A display on its side
        ] {
            let picture = desk(monitors, workspaces, empty: empty)
            for area in Self.areas {
                let plan = MapPlan(picture, on: .window(.zero, area: area))
                assertEquals(Set(plan.screens.keys), Set(picture.workspaces.map(\.name)))
                assertEquals(plan.heads.count, monitors.count)
                let screens = plan.screens.sorted { $0.key < $1.key }
                for (index, screen) in screens.enumerated() {
                    #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(screen.value), "\(screen) of \(workspaces) in \(area)")
                    for other in screens[(index + 1)...] {
                        #expect(!screen.value.insetBy(dx: 0.01, dy: 0.01).intersects(other.value), "\(screen) and \(other) of \(workspaces) in \(area)")
                    }
                }
            }
        }
    }

    /// One display and a workspace for every letter and digit: the prototype put the empty ones into one row, and shrank the map until it
    /// fitted
    @Test func testManyEmptyWorkspacesLeaveTheOthersLarge() throws {
        let display = CGSize(width: 2560, height: 1670)
        let area = CGRect(x: 40, y: 66, width: 1050, height: 726)
        let plan = MapPlan(desk([display], [5], empty: 26), on: .window(.zero, area: area))
        let screens = plan.screens.filter { !$0.key.hasPrefix("empty") }.values
        #expect(try #require(screens.map(\.maxX).max()) - #require(screens.map(\.minX).min()) > 0.95 * area.width)
        assertEquals(Set(plan.screens.filter { $0.key.hasPrefix("empty") }.map(\.value.minY)).count, 2)
    }

    /// From afar and from close by. The prototype placed it on the small map and enlarged it with the camera
    @Test(arguments: [CGRect(x: 40, y: 200, width: 60, height: 39), CGRect(x: 40, y: 220, width: 670, height: 437)])
    func testTheFocusIsOnTheWindowInFront(screen: CGRect) throws {
        let workspace = WorkspacePicture(
            name: "T", isEffectivelyEmpty: false, windows: [WindowPicture(id: 1), WindowPicture(id: 2)], frontToBack: [2, 1],
            places: [1: CGRect(x: 0.01, y: 0.01, width: 0.48, height: 0.98), 2: CGRect(x: 0.51, y: 0.01, width: 0.48, height: 0.98)],
        )
        let front = try #require(workspace.tiles(in: screen.size).first { $0.window.id == 2 })
        assertEquals(workspace.focusFrame(on: screen), front.rect.offsetBy(dx: screen.minX, dy: screen.minY))
        assertEquals(WorkspacePicture(name: "A", isEffectivelyEmpty: true).focusFrame(on: screen), screen)
    }

    /// One sees at once which one is on the screen: it's the largest of its monitor, and the rows beside it end with it
    @Test func testTheWorkspaceOnTheScreenIsTheLargeOne() throws {
        let plan = MapPlan(desk([Self.laptop], [5]), on: .window(.zero, area: Self.areas[1]))
        let shown = try #require(plan.screens["0-0"])
        let (first, second) = try (#require(plan.screens["0-1"]), #require(plan.screens["0-2"]))
        #expect(abs(shown.width / shown.height - Self.laptop.width / Self.laptop.height) < 0.001)
        #expect(shown.height > 2 * first.height)
        #expect(abs(first.minY - shown.minY) < 0.001)
        #expect(abs(second.maxY - shown.maxY) < 0.001)
        assertEquals(first.minX, second.minX) // Two rows
    }

    /// More rows only where two are too few: otherwise the map would look different with every workspace
    @Test func testMoreRowsOnlyForManyWorkspaces() {
        func rows(_ count: Int) -> Int {
            Set(MapPlan(desk([Self.laptop], [count]), on: .window(.zero, area: Self.areas[1])).screens.filter { $0.key != "0-0" }.map { $0.value.minY.rounded() }).count
        }
        assertEquals([3, 9, 15].map(rows), [2, 2, 2])
        #expect(rows(36) > 2)
    }

    /// A monitor that is just being plugged in may have no size yet
    @Test func testAMonitorWithoutASize() {
        let plan = MapPlan(desk([Self.laptop, .zero], [2, 2], empty: 1), on: .window(.zero, area: Self.areas[1]))
        assertEquals(Set(plan.screens.keys), ["0-0", "0-1", "empty-0"])
        assertEquals(MapPlan(DeskPicture(), on: .window(.zero, area: Self.areas[1])).screens, [:])
    }

    @Test func testTheOrderIsThatOfTheMap() {
        assertEquals(MapPlan.order(desk([Self.laptop, Self.display], [2, 2], empty: 1)), ["0-0", "0-1", "1-0", "1-1", "empty-0"])
    }

    /// A workspace that scrolls, with a dialog: the columns go on beyond the screen, one of them out of sight
    @Test func testTheWindowsOnTheScreenOfAWorkspace() {
        let workspace = WorkspacePicture(
            name: "F", isEffectivelyEmpty: false, windows: (1 ... 5).map { WindowPicture(id: OpaqueWindowId($0)) }, frontToBack: [4, 1, 2, 3, 5],
            places: [
                1: CGRect(x: 0, y: 0, width: 0.6, height: 1), 2: CGRect(x: 0.6, y: 0, width: 0.6, height: 1), 3: CGRect(x: 1.2, y: 0, width: 0.6, height: 1),
                4: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4), // And the window 5 has none: it's minimized
            ],
        )
        let tiles = workspace.tiles(in: CGSize(width: 1000, height: 500))
        assertEquals(tiles.map(\.window.id), [2, 1, 4]) // From the back to the front
        assertEquals(tiles.map(\.coversAnother), [false, false, true])
        #expect(abs(tiles[0].visible.maxX + tiles[0].rect.minX - 1000) < 0.001) // Up to the edge of the screen
        assertEquals(tiles[1].visible, CGRect(origin: .zero, size: tiles[1].rect.size))
        assertEquals(WorkspacePicture(name: "A", isEffectivelyEmpty: false, windows: [WindowPicture(id: 1)], frontToBack: [1]).tiles(in: CGSize(width: 1000, height: 500)).count, 0)
    }

    // MARK: - In the panel

    private nonisolated static let panel = MapStage.panel(width: 380)

    @Test func testInThePanelAllWorkspacesAreEquallyLargeInRowsOfThree() {
        for (monitors, workspaces) in [
            ([Self.laptop], [1]), ([Self.laptop], [3]), ([Self.laptop], [4]), ([Self.display], [31]), ([Self.laptop, Self.display], [3, 9]),
            ([CGSize(width: 1080, height: 1895), Self.laptop], [5, 5]), // A display on its side
        ] {
            let picture = desk(monitors, workspaces, empty: 5)
            let plan = MapPlan(picture, on: Self.panel)
            // The empty ones aren't there
            assertEquals(Set(plan.screens.keys), Set(picture.workspaces.filter { !$0.isEffectivelyEmpty }.map(\.name)))
            assertEquals(plan.heads.count, monitors.count > 1 ? monitors.count : 0)
            assertEquals(plan.size.width, 380)
            let screens = plan.screens.sorted { $0.key < $1.key }
            let room = CGRect(origin: .zero, size: plan.size).insetBy(dx: MapPlan.marginInThePanel - 0.01, dy: MapPlan.marginInThePanel - 0.01)
            for (index, screen) in screens.enumerated() {
                assertEquals(screen.value.width, screens[0].value.width)
                let card = CGRect(origin: screen.value.origin, size: CGSize(width: screen.value.width, height: screen.value.height + plan.label))
                #expect(room.contains(card), "\(screen) of \(workspaces)")
                for other in screens[(index + 1)...] { #expect(!card.insetBy(dx: 0.01, dy: 0.01).intersects(other.value), "\(screen) and \(other) of \(workspaces)") }
                for point in [CGPoint(x: screen.value.midX, y: screen.value.midY), CGPoint(x: screen.value.midX, y: card.maxY - 1)] {
                    assertEquals(plan.workspace(at: point), screen.key)
                }
            }
            for (monitor, count) in workspaces.enumerated() {
                let rows = Dictionary(grouping: plan.screens.filter { $0.key.hasPrefix("\(monitor)-") }.values) { $0.minY }
                assertEquals(rows.count, (count + 2) / 3)
                #expect(rows.values.allSatisfy { $0.count <= 3 })
            }
        }
    }

    /// The hand learns where a workspace is. An empty one is there while it's shown, and moves none of the others when it comes or goes
    @Test func testInThePanelEveryWorkspaceKeepsItsPlace() throws {
        func plan(focused: String) -> MapPlan {
            MapPlan(DeskPicture(
                monitors: [MonitorPicture(name: "Monitor", size: Self.laptop)],
                workspaces: ["A", "B", "C", "D", "E"].map {
                    WorkspacePicture(name: $0, isFocused: $0 == focused, isVisible: $0 == focused, isEffectivelyEmpty: $0 == "B")
                },
            ), on: Self.panel)
        }
        let places = plan(focused: "A").screens
        assertEquals(places.keys.sorted(), ["A", "C", "D", "E"])
        for focused in ["C", "D", "E"] { assertEquals(plan(focused: focused).screens, places) }
        var withTheEmptyOne = plan(focused: "B").screens
        let removed = withTheEmptyOne.removeValue(forKey: "B")
        let empty = try #require(removed)
        assertEquals(withTheEmptyOne, places)
        let last = try #require(places["E"])
        #expect(empty.minY > last.minY || empty.minY == last.minY && empty.minX > last.minX)
    }

    /// One sees where a window goes: at least a quarter of the workspace under it stays free, to each side. On the smallest map of the window, and in the panel
    @Test(arguments: [MapStage.window(.zero, area: Self.areas[0]), Self.panel])
    func testAWindowThatIsCarriedIsSmallerThanAWorkspace(stage: MapStage) throws {
        let plan = MapPlan(desk([Self.laptop], [5]), on: stage)
        let smallest = try #require(plan.screens.values.min { $0.width < $1.width }).size
        for screen in plan.screens.values {
            let held = plan.held.of(screen.size)
            #expect(held.width <= smallest.width * (1 - 0.25) && held.height <= smallest.height * (1 - 0.25), "\(held) over \(smallest)")
        }
    }

    /// One of six windows isn't larger in the hand than on its workspace
    @Test func testInThePanelASmallWindowKeepsItsSizeInTheHand() throws {
        let plan = MapPlan(desk([Self.laptop], [5]), on: Self.panel)
        let screen = try #require(plan.screens["0-0"])
        let tile = CGSize(width: screen.width / 3, height: screen.height / 2)
        assertEquals(plan.held.of(tile), tile)
    }

    @Test func testTheCameraPutsTheScreenIntoItsPlace() {
        let screen = CGRect(x: 100, y: 50, width: 160, height: 100)
        let place = CGRect(x: 20, y: 30, width: 800, height: 500)
        assertEquals(Camera(showing: screen, in: place).apply(screen), place)
        assertEquals(Camera().apply(screen), screen)
    }
}

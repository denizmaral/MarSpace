@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MenuBarItemTest {
    init() { setUpWorkspacesForTests() }

    /// - Parameter windows: nil: one for each app, but at least one
    private func workspace(_ name: String, focused: Bool = false, visible: Bool = false, empty: Bool = false, apps: [URL] = [], windows: Int? = nil, monitor: Int = 0) -> WorkspacePicture {
        WorkspacePicture(
            name: name,
            monitorIndex: monitor,
            isFocused: focused,
            isVisible: visible || focused,
            isEffectivelyEmpty: empty,
            windows: (0 ..< (windows ?? (empty ? 0 : max(1, apps.count)))).map { WindowPicture(id: OpaqueWindowId(UInt64($0 + 1)), appBundleUrl: apps.getOrNil(atIndex: $0)) },
        )
    }

    private func state(_ workspaces: [WorkspacePicture], style: MenuBarStyle = .pills, favorites: [String] = [], groupsByMonitor: Bool = false, mode: String? = nil) -> MenuBarState {
        let monitors = (0 ... (workspaces.map(\.monitorIndex).max() ?? 0)).map { MonitorPicture(name: "Monitor \($0)") }
        return MenuBarState(
            style: style,
            desk: DeskPicture(mode: mode, monitors: monitors, workspaces: workspaces),
            settingsHaveProblems: false,
            favorites: favorites,
            groupsByMonitor: groupsByMonitor,
        )
    }

    /// The item moves when the focus goes to another workspace. A new app in the focused workspace is just shown: no
    /// frames are drawn for it
    @Test func testOnlyAChangeOfTheWorkspacesIsAnimated() {
        let onT = state([workspace("T", focused: true), workspace("X")])
        let newApp = state([workspace("T", focused: true, apps: [URL(fileURLWithPath: "/Applications/Xcode.app")]), workspace("X")])
        let onX = state([workspace("T"), workspace("X", focused: true)])
        #expect(onT.looksAnimatedTheSame(as: newApp))
        #expect(!onT.looksAnimatedTheSame(as: onX))
        #expect(!onT.looksAnimatedTheSame(as: state(onT.workspaces, style: .dots)))

        MenuBarAnimator.shared.follow(onT)
        MenuBarAnimator.shared.follow(newApp)
        MenuBarAnimator.shared.follow(onX)
        #expect(MenuBarAnimator.shared.transition?.from == newApp) // The last one that was shown
        #expect(MenuBarAnimator.shared.transition?.progress == 0)
    }

    /// The empty workspace that was left is gone after the change: it shrinks away where it was, after C. Workspace B,
    /// empty and not shown, isn't in the strip
    @Test func testAWorkspaceThatIsGoneStaysInPlaceInTheStrip() {
        let from = [workspace("1"), workspace("B", empty: true), workspace("C"), workspace("Z", focused: true, empty: true)]
        let to = [workspace("1"), workspace("B", empty: true), workspace("C", focused: true)]
        let entries = stripEntries(from: state(from).strip, to: state(to).strip)
        #expect(entries.map(\.name) == ["1", "C", "Z"])
        #expect(entries.last?.from?.isFocused == true)
        #expect(entries.last?.to == nil)
    }

    /// A workspace that gets its first window comes into the strip at its place
    @Test func testANewWorkspaceComesInAtItsPlace() {
        let from = [workspace("1", focused: true), workspace("M", empty: true), workspace("X")]
        let to = [workspace("1", focused: true), workspace("M"), workspace("X")]
        let entries = stripEntries(from: state(from).strip, to: state(to).strip)
        #expect(entries.map(\.name) == ["1", "M", "X"])
        #expect(entries[1].from == nil)
        #expect(entries[1].to != nil)
    }

    /// The favorite workspaces are always in the strip, also when they are empty, and the shown one too: the user sees
    /// where they are. Without favorites, the workspaces with windows
    @Test func testTheStripShowsTheFavoritesAndTheShownWorkspace() {
        let workspaces = [workspace("1"), workspace("B", empty: true), workspace("C"), workspace("T", focused: true), workspace("X")]
        #expect(state(workspaces).strip.map(\.name) == ["1", "C", "T", "X"])
        // In the order of the user (the panel inserts a new favorite at its place in the order of the workspaces)
        #expect(state(workspaces, favorites: ["C", "B"]).strip.map(\.name) == ["C", "B", "T"])
        #expect(!state(workspaces).looksAnimatedTheSame(as: state(workspaces, favorites: ["C"])))
    }

    /// The shown workspace that isn't a favorite comes after the favorites: they stay where they are, under the mouse
    @Test func testTheShownWorkspaceComesAfterTheFavorites() {
        let workspaces = [workspace("1", focused: true), workspace("C"), workspace("X")]
        #expect(state(workspaces, favorites: ["C", "X"]).strip.map(\.name) == ["C", "X", "1"])
    }

    /// From the shown workspace after the favorites to a favorite: it shrinks away at the end
    @Test func testFocusFromAGuestToAFavorite() {
        let from = state([workspace("1"), workspace("C"), workspace("T", focused: true)], favorites: ["1", "C"])
        let to = state([workspace("1"), workspace("C", focused: true), workspace("T")], favorites: ["1", "C"])
        let entries = stripEntries(from: from.strip, to: to.strip)
        #expect(entries.map(\.name) == ["1", "C", "T"])
        #expect(entries.last?.to == nil)
    }

    /// The focused workspace becomes a favorite: it moves from the end to its place, every workspace once
    @Test func testTheFocusedWorkspaceBecomesAFavorite() {
        let workspaces = [workspace("B"), workspace("T", focused: true), workspace("X")]
        let entries = stripEntries(from: state(workspaces, favorites: ["B", "X"]).strip, to: state(workspaces, favorites: ["B", "T", "X"]).strip) // toggleFavorite puts T at its place
        #expect(entries.map(\.name) == ["B", "T", "X"])
        #expect(entries.allSatisfy { $0.from != nil && $0.to != nil })
    }

    /// A window that comes or goes is animated in the styles that show the windows
    @Test func testAWindowThatComesIsAnimatedWhereTheWindowsAreShown() {
        let one = [workspace("T", focused: true), workspace("X")]
        let two = [workspace("T", focused: true, apps: [URL(fileURLWithPath: "/a.app"), URL(fileURLWithPath: "/b.app")]), workspace("X")]
        #expect(!state(one, style: .panes).looksAnimatedTheSame(as: state(two, style: .panes)))
        #expect(!state(one, style: .skyline).looksAnimatedTheSame(as: state(two, style: .skyline)))
        #expect(state(one, style: .pills).looksAnimatedTheSame(as: state(two, style: .pills)))
    }

    /// A click in the middle of a workspace focuses it, a click on the focused one opens the panel. The workspaces end
    /// where the drawing ends
    @Test(arguments: MenuBarStyle.allCases.filter(\.showsStrip), [nil, "R", "É"])
    func testAClickOnAWorkspaceFindsIt(style: MenuBarStyle, mode: String?) throws {
        let item = state([workspace("1"), workspace("C"), workspace("T", focused: true), workspace("X"), workspace("Z")], style: style, mode: mode)
        let slots = MenuBarItemContent.workspaceSlots(item, .white)
        let width = try CGFloat(#require(MenuBarItemContent(state: item, transition: nil, color: .white).cgImage).width)
        #expect(slots.map(\.name) == ["1", "C", "T", "X", "Z"])
        #expect(abs((slots.last?.maxX ?? 0) - width) <= 1)
        for slot in slots {
            let clicked = MenuBarClicks.clickedWorkspace(item, atFraction: (slot.minX + slot.maxX) / 2 / width)
            #expect(clicked == (slot.name == "T" ? nil : slot.name))
        }
    }

    /// The other styles have no workspaces to click on: the panel opens
    @Test(arguments: MenuBarStyle.allCases.filter { !$0.showsStrip })
    func testAStyleWithoutARowHasNoWorkspacesToClickOn(style: MenuBarStyle) {
        let item = state([workspace("1"), workspace("T", focused: true)], style: style)
        #expect(MenuBarItemContent.workspaceSlots(item, .white).isEmpty)
        #expect(MenuBarClicks.clickedWorkspace(item, atFraction: 0.1) == nil)
    }

    /// A window that comes or goes is animated only where it changes the look of the style
    @Test func testEveryStyleAnimatesItsOwnWindowCounts() {
        func animates(_ style: MenuBarStyle, _ from: Int, _ to: Int) -> Bool {
            !state([workspace("T", focused: true, windows: from)], style: style).looksAnimatedTheSame(as: state([workspace("T", focused: true, windows: to)], style: style))
        }
        #expect(animates(.panes, 3, 4))
        #expect(!animates(.panes, 4, 5))
        #expect(!animates(.dots, 1, 2))
    }

    /// Grouped by monitor, the workspaces of a monitor are together, and the pills put a bay around them. Can't be seen
    /// with one monitor: the monitors are made up here
    @Test func testBaysGroupTheWorkspacesByMonitor() throws {
        let workspaces = [workspace("1"), workspace("C", monitor: 1), workspace("T", focused: true), workspace("X", visible: true, monitor: 1)]
        let item = state(workspaces, groupsByMonitor: true)
        #expect(item.strip.map(\.name) == ["1", "T", "C", "X"])
        let slots = MenuBarItemContent.workspaceSlots(item, .white)
        #expect(slots[2].minX - slots[1].maxX == 12) // The gap between the bays
        let width = try CGFloat(#require(MenuBarItemContent(state: item, transition: nil, color: .white).cgImage).width)
        #expect(abs((slots.last?.maxX ?? 0) - width) <= 1)
        #expect(MenuBarClicks.clickedWorkspace(item, atFraction: (slots[2].minX + slots[2].maxX) / 2 / width) == "C")
        #expect(state(workspaces).strip.map(\.name) == ["1", "C", "T", "X"]) // Not grouped
    }

    // MARK: - What the item is drawn again for

    /// The state of every style, as the item gets it after a session
    private func states() -> [MenuBarStyle: MenuBarState] {
        Desk.shared.takePicture()
        return Dictionary(uniqueKeysWithValues: MenuBarStyle.allCases.map { ($0, TrayMenuModel.shared.menuBarStateForPreview(in: $0)) })
    }

    /// The styles whose item is drawn again after the change. None of these changes is animated
    private func drawnAgain(after change: () -> Void) -> Set<MenuBarStyle> {
        let before = states()
        change()
        let after = states()
        return Set(MenuBarStyle.allCases.filter { style in
            guard let old = before[style], let new = after[style] else { return false }
            #expect(old.looksAnimatedTheSame(as: new), "\(style)")
            return old != new
        })
    }

    @Test func testAWindowThatGetsTheFocusOrMovesChangesOnlyTheStylesThatShowIt() {
        let workspace = Workspace.get(byName: name)
        #expect(workspace.focusWorkspace())
        let other = Workspace.get(byName: "other")
        let windows = (1 ... 2).map { TestWindow.new(id: OpaqueWindowId($0), parent: workspace.rootTilingContainer) }
        let hidden = (3 ... 4).map { TestWindow.new(id: OpaqueWindowId($0), parent: other.rootTilingContainer) }
        _ = windows[1].focusWindow()
        let watch = Desk.shared.watchFocusedWorkspace(pixels: WindowMap.size)
        #expect(drawnAgain { _ = windows[0].focusWindow() } == [.deck, .map])
        #expect(drawnAgain { windows[0].setWeight(.h, windows[0].getWeight(.h) * 3) } == [.map])
        #expect(drawnAgain { hidden[0].markAsMostRecentChild() } == []) // The styles show the windows of the focused workspace
        #expect(drawnAgain {} == [])
        withExtendedLifetime(watch) {}
    }

    /// An empty workspace is kept only if it's persistent. A favorite one is in the strip anyway, at its place
    @Test func testAFavoriteWorkspaceThatIsGone() {
        let item = state([workspace("1"), workspace("T", focused: true)], favorites: ["C", "T", "C"])
        #expect(item.workspaces.map(\.name) == ["1", "C", "T"])
        #expect(item.strip.map(\.name) == ["C", "T", "C"])
        #expect(item.workspaces[1].isEffectivelyEmpty)
        let width = CGFloat(MenuBarItemContent(state: item, transition: nil, color: .white).cgImage?.width ?? 0)
        let slot = MenuBarItemContent.workspaceSlots(item, .white)[0]
        #expect(MenuBarClicks.clickedWorkspace(item, atFraction: (slot.minX + slot.maxX) / 2 / width) == "C")
    }

    // MARK: - Deck, Map and Dial

    private func focused(front: OpaqueWindowId, places: [OpaqueWindowId: CGRect]? = nil) -> WorkspacePicture {
        var workspace = workspace("T", focused: true, apps: ["/a.app", "/b.app", "/c.app"].map { URL(fileURLWithPath: $0) })
        workspace.frontToBack = [front] + workspace.windows.map(\.id).filter { $0 != front }
        workspace.places = places
        return workspace
    }

    /// The deck is dealt again for another app in front only. The row of “Workspace and apps” never changes with the focus
    @Test func testTheAppInFrontIsOnTopOfTheDeck() {
        #expect(AppDeck(focused(front: 1)) != AppDeck(focused(front: 2)))
        #expect(AppDeck(focused(front: 1)) == AppDeck(focused(front: 1)))
        #expect(AppRow(focused(front: 1)) == AppRow(focused(front: 2)))
        #expect(AppDeck(focused(front: 1)).width < AppRow(focused(front: 1)).width) // Though its icons are bigger
        #expect(AppDeck(nil).width == 0)
    }

    /// How much of the color of the item is at a place of the map, from 0 to 1
    private func inkOfTheMap(_ workspace: WorkspacePicture) throws -> (CGPoint) -> CGFloat {
        let image = try #require(MenuBarItemContent(state: state([workspace], style: .map), transition: nil, color: .white).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let left = CGFloat(image.width) - WindowMap.size.width
        return { place in
            let x = left + place.x * WindowMap.size.width
            let y = (MenuBarItemContent.height - WindowMap.size.height) / 2 + place.y * WindowMap.size.height
            return bitmap.colorAt(x: Int(x), y: Int(y))?.alphaComponent ?? -1
        }
    }

    /// The left half, and two windows on the right. The one in front is lit
    @Test func testTheMapShowsTheWindowsWhereTheyAre() throws {
        let places: [OpaqueWindowId: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 0.5, height: 1), 2: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5), 3: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5),
        ]
        let ink = try inkOfTheMap(focused(front: 2, places: places))
        let (left, top, bottom) = (ink(CGPoint(x: 0.25, y: 0.5)), ink(CGPoint(x: 0.75, y: 0.25)), ink(CGPoint(x: 0.75, y: 0.75)))
        #expect(top > 0.95)
        #expect(abs(left - 0.38) < 0.05)
        #expect(abs(bottom - 0.38) < 0.05)
        #expect(ink(CGPoint(x: 0.5, y: 0.25)) < 0.05) // The gap
    }

    /// A window that lies on another one is cut out of it. An empty workspace is an outline
    @Test func testAWindowInFrontOfAnotherOneInTheMap() throws {
        let ink = try inkOfTheMap(focused(front: 2, places: [1: CGRect(x: 0, y: 0, width: 1, height: 1), 2: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)]))
        #expect(ink(CGPoint(x: 0.5, y: 0.5)) > 0.95)
        #expect(abs(ink(CGPoint(x: 0.1, y: 0.5)) - 0.38) < 0.05)
        #expect(ink(CGPoint(x: 0.235, y: 0.5)) < 0.2) // The line around it
        let empty = try inkOfTheMap(workspace("T", focused: true, empty: true))
        #expect(empty(CGPoint(x: 0.5, y: 0.5)) < 0.05)
        #expect(empty(CGPoint(x: 0.5, y: 0)) > 0.3)
    }

    /// Nothing next to the item moves when the dial turns, or when there are more workspaces
    @Test func testTheDialIsAlwaysEquallyWide() throws {
        let names = (0 ..< 20).map { String(UnicodeScalar(UInt8(65 + $0))) } // A … T
        func dial(_ count: Int, focused: Int) -> MenuBarState {
            state(names.prefix(count).enumerated().map { workspace($0.element, focused: $0.offset == focused) }, style: .dial)
        }
        func width(_ state: MenuBarState, _ transition: MenuBarTransition? = nil) throws -> Int {
            try #require(MenuBarItemContent(state: state, transition: transition, color: .white).cgImage).width
        }
        let three = dial(3, focused: 0)
        let twenty = dial(20, focused: 10)
        #expect(try width(three) == width(twenty))
        #expect(try width(three) == width(dial(3, focused: 2), MenuBarTransition(from: three, progress: 0.4, reduceMotion: false)))
        #expect(MenuBarItemContent.workspaceSlots(three, .white).map(\.name) == ["A", "B", "C"])
        #expect(MenuBarItemContent.workspaceSlots(twenty, .white).map(\.name) == ["I", "J", "K", "L", "M"])
    }

    /// The focus mark stretches on its way like a drop, and is a little flatter halfway
    @Test func testTheDropStretches() {
        let from = CGRect(x: 0, y: 5, width: 20, height: 30), to = CGRect(x: 100, y: 5, width: 20, height: 30)
        #expect(dropRect(from: from, to: to, 0) == from)
        #expect(dropRect(from: from, to: to, 1) == to)
        let halfway = dropRect(from: from, to: to, 0.5)
        #expect(halfway.width > 20 && halfway.height < 30)
        #expect(dropRect(from: to, to: from, 0.5).width > 20) // Leftwards too
    }
}

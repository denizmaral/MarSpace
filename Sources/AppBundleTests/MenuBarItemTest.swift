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
    @Test(arguments: MenuBarStyle.allCases.filter(\.showsStrip), [nil, "R", "X\u{302}"])
    func testAClickOnAWorkspaceFindsIt(style: MenuBarStyle, mode: String?) throws {
        let item = state([workspace("1"), workspace("C"), workspace("T", focused: true), workspace("X"), workspace("Z")], style: style, mode: mode)
        let slots = MenuBarItemContent.workspaceSlots(item, .white)
        let width = try CGFloat(#require(MenuBarItemContent(state: item, transition: nil, color: .white).cgImage).width)
        #expect(slots.map(\.name) == ["1", "C", "T", "X", "Z"])
        #expect(abs((slots.last?.maxX ?? 0) - width) <= 1)
        #expect(slots.map { MenuBarClicks.clickedWorkspace(item, atFraction: ($0.minX + $0.maxX) / 2 / width) } == ["1", "C", nil, "X", "Z"])
    }

    /// There is no symbol for it, and an image without its symbol is an empty space
    @Test func testABindingModeWithAMarkOnItsLetterIsShown() throws {
        let item = state([workspace("T", focused: true)], mode: "X\u{302}")
        let ink = try pixels(item)
        let mode = Int(MenuBarItemContent.workspaceSlots(item, .white)[0].minX)
        #expect((0 ..< mode).contains { x in (0 ..< Int(MenuBarItemContent.height)).contains { ink(CGFloat(x), CGFloat($0)).alphaComponent > 0.5 } })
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

    /// Of the item at rest, in the pixels of its drawing
    private func pixels(_ state: MenuBarState) throws -> (CGFloat, CGFloat) -> NSColor {
        let image = try #require(MenuBarItemContent(state: state, transition: nil, color: .white).cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        return { x, y in bitmap.colorAt(x: Int(x), y: Int(y)) ?? .clear }
    }

    /// The card in front covers a part of the next one, whichever app is in front. The other ones keep their order
    @Test func testTheAppInFrontIsOnTopOfTheDeck() throws {
        for (path, color) in [("/a.app", NSColor.red), ("/b.app", .green), ("/c.app", .blue)] {
            let icon = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
            AppIconCache.setIconForTest(icon, of: URL(fileURLWithPath: path))
        }
        // In the middle of what each card shows, and where the first one lies on the second one
        func cards(front: OpaqueWindowId) throws -> [String] {
            let state = state([focused(front: front)], style: .deck)
            let color = try pixels(state)
            let left = NameTile.width("T") + AppDeck.gap
            return [9, 25, 41, 59].map { x in
                let color = color(left + x, MenuBarItemContent.height / 2)
                return [("red", color.redComponent), ("green", color.greenComponent), ("blue", color.blueComponent)].max { $0.1 < $1.1 }?.0 ?? ""
            }
        }
        #expect(try cards(front: 1) == ["red", "red", "green", "blue"])
        #expect(try cards(front: 2) == ["green", "green", "red", "blue"])
        #expect(try cards(front: 3) == ["blue", "blue", "red", "green"])
    }

    /// The row of “Workspace and apps” never changes with the focus, the deck does. Its icons are bigger, but it's narrower
    @Test func testTheDeckAndTheRowOfTheApps() {
        #expect(AppRow(focused(front: 1)) == AppRow(focused(front: 2)))
        #expect(AppDeck(focused(front: 1)) != AppDeck(focused(front: 2)))
        #expect(AppDeck(focused(front: 1)).width < AppRow(focused(front: 1)).width)
        #expect(AppDeck(nil).width == 0)
    }

    /// How much of the color of the item is at a place of the map, from 0 to 1
    private func inkOfTheMap(_ workspace: WorkspacePicture) throws -> (CGPoint) -> CGFloat {
        let color = try pixels(state([workspace], style: .map))
        let left = NameTile.width(workspace.name) + WindowMap.gap
        return { place in
            let y = (MenuBarItemContent.height - WindowMap.size.height) / 2 + place.y * WindowMap.size.height
            return color(left + place.x * WindowMap.size.width, y).alphaComponent
        }
    }

    /// The item watches where the windows are while its style is Map, from the first drawing on
    @Test func testTheItemHasThePlacesOfTheWindowsForTheStyleMap() {
        let model = TrayMenuModel.shared
        let workspace = Workspace.get(byName: name)
        #expect(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        Desk.shared.takePicture()
        defer {
            model.previewMenuBarStyle(nil)
            _ = model.menuBarStateToDraw()
        }
        func places() -> [OpaqueWindowId: CGRect]? { model.menuBarStateToDraw().focusedWorkspace?.places }
        model.previewMenuBarStyle(.pills)
        #expect(places() == nil)
        model.previewMenuBarStyle(.map)
        #expect(places() == [1: CGRect(x: 0, y: 0, width: 1, height: 1)])
        Desk.shared.takePicture() // The next session finds the watch of the item: it isn't a new one for every drawing
        #expect(Desk.shared.picture.focusedWorkspace?.places == [1: CGRect(x: 0, y: 0, width: 1, height: 1)])
        model.previewMenuBarStyle(.pills)
        #expect(places() == nil)
        Desk.shared.takePicture()
        #expect(Desk.shared.picture.focusedWorkspace?.places == nil) // And nobody pays for them any more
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
        let unknown = try inkOfTheMap(focused(front: 1)) // Nobody watches: that isn't an empty workspace
        #expect(unknown(CGPoint(x: 0.5, y: 0)) < 0.05)
    }

    private func width(_ state: MenuBarState, _ transition: MenuBarTransition? = nil) throws -> Int {
        try #require(MenuBarItemContent(state: state, transition: transition, color: .white).cgImage).width
    }

    private func dial(_ names: [String], focused: Int) -> MenuBarState {
        state(names.enumerated().map { workspace($0.element, focused: $0.offset == focused) }, style: .dial)
    }

    /// Nothing next to the item moves when the dial turns, or when there are more workspaces, whichever letters they have
    @Test func testTheDialIsAlwaysEquallyWideWithNamesOfOneLetter() throws {
        let all = "123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
        let narrow = dial(["1", "I", "J"], focused: 0)
        let expected = try width(narrow)
        for focused in all.indices { #expect(try width(dial(all, focused: focused)) == expected, "\(all[focused])") }
        #expect(try width(dial(["M", "W"], focused: 1)) == expected)
        #expect(try width(dial(["1", "I", "J"], focused: 2), MenuBarTransition(from: narrow, progress: 0.4, reduceMotion: false)) == expected)
    }

    /// The limit of that: a longer name needs its room. The dial has it from the start, so it doesn't grow while it turns
    @Test func testTheDialHasRoomForLongerNames() throws {
        let names = ["1", "2", "web", "3", "4", "5", "6"]
        let expected = try width(dial(names, focused: 2))
        #expect(try expected > width(dial(["1", "2", "3"], focused: 1)))
        for focused in names.indices { #expect(try width(dial(names, focused: focused)) == expected) }
    }

    @Test func testTheNeighborsOnTheDialAreClicked() {
        #expect(MenuBarItemContent.workspaceSlots(dial(["A", "B", "C"], focused: 0), .white).map(\.name) == ["A", "B", "C"])
        #expect(MenuBarItemContent.workspaceSlots(dial("ABCDEFGHIJ".map(String.init), focused: 5), .white).map(\.name) == ["D", "E", "F", "G", "H"])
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

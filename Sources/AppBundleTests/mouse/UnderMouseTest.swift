@testable import AppBundle
import AppKit
import Common
import Testing

/// Which window a check of focus-follows-mouse finds under the mouse, and what it focuses: from the answers of macOS to its end
@MainActor
@Suite(.serializedGlobally)
struct UnderMouseTest {
    init() {
        setUpWorkspacesForTests()
        check(Workspace.get(byName: name).focusWorkspace())
    }

    private let start = ContinuousClock.now
    private func at(_ milliseconds: Int) -> ContinuousClock.Instant { start + .milliseconds(milliseconds) }

    // Recorded on macOS 27.2 on 2026-12-25: six Terminal windows on a screen of 2560x1707, and a click on the wallpaper
    nonisolated private static let tiles: [CGWindowID: CGRect] = [
        1: CGRect(x: 11, y: 45, width: 839, height: 771), 2: CGRect(x: 11, y: 829, width: 839, height: 777),
        3: CGRect(x: 860, y: 41, width: 839, height: 777), 4: CGRect(x: 860, y: 829, width: 839, height: 777),
        5: CGRect(x: 1709, y: 38, width: 839, height: 623), 6: CGRect(x: 1709, y: 665, width: 839, height: 945),
    ]
    /// Of WindowManager, over the whole screen while the desktop is shown
    nonisolated private static let cover = WindowOnTheScreen(id: 100, pid: 100, layer: 18, bounds: CGRect(x: 0, y: 0, width: 2560, height: 1707))
    nonisolated private static func onTheScreen(_ origins: [CGWindowID: CGPoint] = [:]) -> [WindowOnTheScreen] {
        tiles.sorted { $0.key < $1.key }.map { id, tile in
            WindowOnTheScreen(id: id, pid: 1, layer: 0, bounds: CGRect(origin: origins[id] ?? tile.origin, size: tile.size))
        }
    }
    /// 50 ms after the click, the windows are on their way
    nonisolated private static let desktopIsAboutToBeShown = [cover] + onTheScreen([
        1: CGPoint(x: -362, y: 43), 2: CGPoint(x: -362, y: 982), 3: CGPoint(x: 860, y: 776), 4: CGPoint(x: 859, y: 1214),
        5: CGPoint(x: 2082, y: 39), 6: CGPoint(x: 2082, y: 783),
    ])
    nonisolated private static let desktopIsShown = [cover] + onTheScreen([
        1: CGPoint(x: -827, y: 42), 2: CGPoint(x: -827, y: 1174), 3: CGPoint(x: 862, y: 1695), 4: CGPoint(x: 859, y: 1695),
        5: CGPoint(x: 2548, y: 42), 6: CGPoint(x: 2548, y: 931),
    ])

    /// The windows at their tiles, the mouse over the wallpaper
    private func setUpTheTiles(focused: CGWindowID) async -> [CGWindowID: TestWindow] {
        let root = Workspace.get(byName: name).rootTilingContainer
        var windows: [CGWindowID: TestWindow] = [:]
        for (id, tile) in Self.tiles.sorted(by: { $0.key < $1.key }) {
            let window = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: root)
            window.setAxFrame(tile.origin, tile.size)
            windows[id] = window
        }
        #expect(windows[focused]?.focusWindow() == true)
        await checkOnFocusChangedCallbacks_nonCancellable()
        mouseTracker = FocusFollowsMouseTracker()
        return windows
    }

    /// The mouse moves to the location, the app whose tile is there says that its window is there
    /// - Returns: the window that gets the focus
    private func move(to location: CGPoint, at milliseconds: Int, _ windows: [CGWindowID: TestWindow], onTheScreen: [WindowOnTheScreen], element: UnderMouse.Element? = nil) async throws -> Window? {
        let move = mouseTracker.mouseMoved(
            to: location, focused: globalFocus.windowOrNil, focusChanges: focusChangesByOtherMeans, now: at(milliseconds),
            windowsAt: { Workspace.get(byName: name).windowsThatTheMouseMayFocus($0) }, frontmost: { _ in nil },
            desktop: { mainMonitorInfo.desktop },
        )
        switch move {
            case .stay, .leave: return nil
            case .enter, .recheck: break
        }
        let tile = Self.tiles.first { $0.value.contains(location) }?.key
        let found = UnderMouse(location: location, element: element ?? tile.map(UnderMouse.Element.window) ?? .unknown, windows: onTheScreen)
        return try await windowToFocus(found, now: at(milliseconds)) { windows[$0.id] }
    }

    /// In the middle of a tile, on the point at the edge of the screen where the window that was moved away still is, and over a window on its way
    @Test(arguments: [
        (CGPoint(x: 400, y: 400), desktopIsShown), (CGPoint(x: 11.5, y: 400), desktopIsShown), (CGPoint(x: 50, y: 400), desktopIsAboutToBeShown),
    ])
    func testTheMouseFocusesNothingWhileTheDesktopIsShown(_ location: CGPoint, _ onTheScreen: [WindowOnTheScreen]) async throws {
        let windows = await setUpTheTiles(focused: 6)
        assertEquals(try await move(to: location, at: 0, windows, onTheScreen: onTheScreen), nil)
        assertEquals(try await move(to: location, at: 200, windows, onTheScreen: onTheScreen), nil)
        // The windows are back
        assertEquals(try await move(to: location, at: 400, windows, onTheScreen: Self.onTheScreen()), windows[1])
    }

    /// A file on the desktop was opened: its window has the focus, the others are back, and the mouse is where a tile is
    @Test func testTheWindowThatWasOpenedFromTheDesktopKeepsTheFocus() async throws {
        let windows = await setUpTheTiles(focused: 6)
        let location = CGPoint(x: 400, y: 400)
        assertEquals(try await move(to: location, at: 0, windows, onTheScreen: Self.desktopIsShown), nil)
        #expect(windows[5]?.focusWindow() == true)
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(try await move(to: location, at: 200, windows, onTheScreen: Self.onTheScreen()), nil)
        assertEquals(try await move(to: location, at: 400, windows, onTheScreen: Self.onTheScreen()), nil)
        // The mouse enters another one
        assertEquals(try await move(to: CGPoint(x: 1200, y: 400), at: 600, windows, onTheScreen: Self.onTheScreen()), windows[3])
    }

    /// The Space of a window in macOS fullscreen was shown, and the user swiped back. It belongs to the same workspace, so the windows under the mouse
    /// are the same for MarSpace. The mouse was over the window in fullscreen: the owner decided on 2026-11-20 that the mouse wins then
    @Test func testTheMouseComesBackFromAFullscreenSpaceOfTheSameWorkspace() async throws {
        var windows = await setUpTheTiles(focused: 6)
        let fullscreen = TestWindow.new(id: 7, parent: Workspace.get(byName: name).macOsNativeFullscreenWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 2560, height: 1707))
        windows[7] = fullscreen
        #expect(fullscreen.focusWindow())
        await checkOnFocusChangedCallbacks_nonCancellable()
        let location = CGPoint(x: 400, y: 400)
        let onTheDesktop = windows.values.filter { $0 != fullscreen }
        for window in onTheDesktop { window.lifeStatus = .onHiddenSpace }
        let itsSpace = [WindowOnTheScreen(id: 7, pid: 7, layer: 0, bounds: Self.cover.bounds)]
        assertEquals(try await move(to: location, at: 0, windows, onTheScreen: itsSpace, element: .window(nativeWindowId: 7)), nil)
        for window in onTheDesktop { window.lifeStatus = .alive }
        #expect(windows[6]?.focusWindow() == true)
        await checkOnFocusChangedCallbacks_nonCancellable()
        assertEquals(try await move(to: location, at: 200, windows, onTheScreen: Self.onTheScreen()), windows[1])
    }

    // MARK: Written by hand

    private func found(_ element: UnderMouse.Element, at location: CGPoint = CGPoint(x: 400, y: 400), _ onTheScreen: [WindowOnTheScreen], _ windows: [CGWindowID: TestWindow]) async throws -> Window? {
        try await UnderMouse(location: location, element: element, windows: onTheScreen).window { windows[$0.id] }
    }

    /// The accessibility API doesn't always know the window
    @Test func testTheWindowServerTellsTheWindowThatTheAccessibilityApiDoesntKnow() async throws {
        let windows = await setUpTheTiles(focused: 6)
        let behind = WindowOnTheScreen(id: 8, pid: 8, layer: 0, bounds: Self.cover.bounds)
        let menu = WindowOnTheScreen(id: 9, pid: 1, layer: 101, bounds: CGRect(x: 300, y: 300, width: 200, height: 200))
        assertEquals(try await found(.unknown, Self.onTheScreen() + [behind], windows), windows[1])
        assertEquals(try await found(.partOfApp(1), [behind] + Self.onTheScreen(), windows), windows[1])
        assertEquals(try await found(.partOfApp(1), [menu] + Self.onTheScreen(), windows), nil)
        assertEquals(try await found(.partOfApp(8), [menu] + Self.onTheScreen(), windows), nil)
        assertEquals(try await found(.unknown, Self.desktopIsShown, windows), nil)
    }

    /// The sheet reaches beyond its window: the mouse over it is over the window that it's attached to
    @Test func testASheetThatIsWiderThanItsWindow() async throws {
        let windows = await setUpTheTiles(focused: 6)
        assertEquals(try await found(.window(nativeWindowId: 1), at: CGPoint(x: 900, y: 400), Self.onTheScreen(), windows), windows[1])
    }

    /// The tiles aren't whole points, and the app or the window server rounds them
    @Test func testARoundedFrameIsTheSamePlace() async throws {
        let windows = await setUpTheTiles(focused: 6)
        windows[1]?.axRectForTest = Rect(topLeftX: 11.5, topLeftY: 45, width: 838.5, height: 771)
        assertEquals(try await found(.window(nativeWindowId: 1), Self.onTheScreen(), windows), windows[1])
    }
}

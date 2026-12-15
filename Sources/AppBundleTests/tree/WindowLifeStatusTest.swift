@testable import AppBundle
import AppKit
import Common
import Testing

/// A window that its app doesn't list: a native tab in the background, or a window on a macOS Space that isn't shown
@MainActor
@Suite(.serializedGlobally)
struct WindowLifeStatusTest {
    init() { setUpWorkspacesForTests() }

    private let left = CGRect(x: 0, y: 40, width: 900, height: 1000)
    private let right = CGRect(x: 900, y: 40, width: 900, height: 1000)
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)

    /// The Space of another app in macOS fullscreen is shown: the app lists nothing, and nobody has to be asked
    @Test func testTheWindowsOfTheDesktopAreOnAHiddenSpace() {
        let statuses = WindowLifeStatus.of([1, 2], listed: [], before: [1: .alive, 2: .alive]) {
            Issue.record("The window server is asked")
            return [:]
        }
        assertEquals(statuses, [1: .onHiddenSpace, 2: .onHiddenSpace])
    }

    /// Window 1 of the app went to macOS fullscreen, the other one stays on the desktop
    @Test func testTheOtherWindowOfAnAppInFullscreenIsOnAHiddenSpace() {
        let statuses = WindowLifeStatus.of([1, 2], listed: [1], before: [1: .alive, 2: .alive]) { [1: screen, 2: right] }
        assertEquals(statuses, [1: .alive, 2: .onHiddenSpace])
    }

    /// Window 2 was merged into the tabs of window 1
    @Test func testATabInTheBackgroundHasTheFrameOfTheOneInFront() {
        let statuses = WindowLifeStatus.of([1, 2, 3], listed: [1, 3], before: [1: .alive, 2: .alive, 3: .alive]) { [1: left, 2: left, 3: right] }
        assertEquals(statuses, [1: .alive, 2: .backgroundTab, 3: .alive])
    }

    /// A fullscreen Space is shown and left again: the tab is a tab all the time, its window comes back
    @Test func testATabStaysATabWhileItsSpaceIsHidden() {
        let hidden = WindowLifeStatus.of([1, 2], listed: [], before: [1: .alive, 2: .backgroundTab]) { [:] }
        assertEquals(hidden, [1: .onHiddenSpace, 2: .backgroundTab])
        let shown = WindowLifeStatus.of([1, 2], listed: [1], before: hidden) { [1: left, 2: left] }
        assertEquals(shown, [1: .alive, 2: .backgroundTab])
        let apart = WindowLifeStatus.of([1, 2], listed: [1, 2], before: shown) { [:] }
        assertEquals(apart, [1: .alive, 2: .alive])
    }

    /// A window on another macOS Space for long: the window server is asked once, not in every refresh session
    @Test func testTheWindowServerIsAskedOnlyWhenTheListChanged() {
        var asked = 0
        var statuses: [UInt32: WindowLifeStatus] = [1: .alive, 2: .alive]
        for _ in 0 ..< 3 {
            statuses = WindowLifeStatus.of([1, 2], listed: [1], before: statuses) {
                asked += 1
                return [1: left, 2: right]
            }
        }
        assertEquals(statuses, [1: .alive, 2: .onHiddenSpace])
        assertEquals(asked, 1)
    }

    /// Only the frames tell: a maximized window on a Space that isn't shown looks like a tab behind the maximized window that
    /// is listed. It isn't shown in the panel, as before there were two states
    @Test func testAWindowOfAHiddenSpaceWithTheSameFrameIsTakenForATab() {
        let statuses = WindowLifeStatus.of([1, 2], listed: [1], before: [1: .alive, 2: .alive]) { [1: left, 2: left] }
        assertEquals(statuses, [1: .alive, 2: .backgroundTab])
    }

    /// The app lists a window that MarSpace didn't register (e.g. the mouse is down)
    @Test func testAListedWindowThatIsntKnownIsLeftOut() {
        assertEquals(WindowLifeStatus.of([1], listed: [1, 7], before: [:]) { [:] }, [1: .alive])
    }

    /// Window 1 isn't listed anymore, window 2 is
    @Test func testATabSwapKeepsTheFrame() {
        let frames: [UInt32: CGRect] = [1: left, 2: left, 3: screen]
        func swap(to appeared: UInt32, _ gone: WindowLifeStatus?, _ frames: [UInt32: CGRect]) -> Bool {
            WindowLifeStatus.isTabSwap(1, appeared, gone.map { [1: $0, appeared: .alive] } ?? [appeared: .alive]) { frames }
        }
        #expect(swap(to: 2, .backgroundTab, frames))
        #expect(!swap(to: 3, .onHiddenSpace, frames)) // Window 3 went to macOS fullscreen
        #expect(swap(to: 2, nil, [2: left])) // The tab in front was closed
        #expect(swap(to: 3, nil, [3: screen])) // Also when an unrelated window opened: a closed window has no frame to compare
    }

    /// Another tab comes to the front: it takes the place of the one that was there. The window server is asked once for both
    /// decisions, what the window is that went away and whether the tabs were swapped
    @Test func testARefreshSwapsTheTabs() {
        var statuses = WindowLifeStatuses()
        var asked = 0
        func refresh(_ existing: Set<UInt32>, listed: Set<UInt32>) -> (statuses: [UInt32: WindowLifeStatus], tabSwap: WindowLifeStatuses.TabSwap?) {
            statuses.refresh(existing: existing, listed: listed, isManaged: { _ in true }) {
                asked += 1
                return [1: left, 2: left]
            }
        }
        _ = refresh([1], listed: [1])
        assertEquals(asked, 0)
        let swapped = refresh([1, 2], listed: [2])
        assertEquals(swapped.statuses, [2: .alive])
        assertEquals(swapped.tabSwap, .init(gone: 1, appeared: 2))
        assertEquals(asked, 1)
        let after = refresh([2], listed: [2])
        assertEquals(after.statuses, [2: .alive])
        assertEquals(after.tabSwap, nil)
        assertEquals(asked, 1)
    }

    /// The fullscreen window of an app is left, its other window on the desktop is shown: two windows, not two tabs
    @Test func testARefreshKeepsTheWindowsOfTwoSpacesApart() {
        var statuses = WindowLifeStatuses()
        func refresh(listed: Set<UInt32>) -> (statuses: [UInt32: WindowLifeStatus], tabSwap: WindowLifeStatuses.TabSwap?) {
            statuses.refresh(existing: [1, 2], listed: listed, isManaged: { _ in true }) { [1: screen, 2: right] }
        }
        assertEquals(refresh(listed: [1]).statuses, [1: .alive, 2: .onHiddenSpace])
        let left = refresh(listed: [2])
        assertEquals(left.statuses, [1: .onHiddenSpace, 2: .alive])
        assertEquals(left.tabSwap, nil)
    }

    /// A popup has no place to hand over
    @Test func testARefreshDoesntSwapAWindowThatIsntManaged() {
        var statuses = WindowLifeStatuses()
        _ = statuses.refresh(existing: [1], listed: [1], isManaged: { _ in false }) { [:] }
        let refreshed = statuses.refresh(existing: [2], listed: [2], isManaged: { _ in false }) { [:] }
        assertEquals(refreshed.statuses, [2: .alive])
        assertEquals(refreshed.tabSwap, nil)
    }

    /// The panel while a window is in macOS fullscreen: every workspace has its windows, the fullscreen one too. A tab in the
    /// background is a part of its window
    @Test func testThePanelShowsTheWindowsWhileAFullscreenSpaceIsShown() {
        let desktop = Workspace.get(byName: "a")
        for id in 1 ... 3 { TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: desktop.rootTilingContainer).lifeStatus = .onHiddenSpace }
        TestWindow.new(id: 4, parent: desktop.rootTilingContainer).lifeStatus = .backgroundTab
        TestWindow.new(id: 6, parent: desktop.floatingWindowsContainer).lifeStatus = .onHiddenSpace
        TestWindow.new(id: 7, parent: desktop.macOsNativeHiddenAppsWindowsContainer) // ⌘H
        TestWindow.new(id: 8, parent: macosPopupWindowsContainer)
        TestWindow.new(id: 9, parent: macosMinimizedWindowsContainer)
        let browser = Workspace.get(byName: "b")
        let fullscreen = TestWindow.new(id: 5, parent: browser.macOsNativeFullscreenWindowsContainer)
        _ = fullscreen.focusWindow()
        updateTrayText()
        let shown = TrayMenuModel.shared.workspaces.reduce(into: [String: [OpaqueWindowId]]()) { $0[$1.name] = $1.windows.map(\.windowId) }
        assertEquals(shown["a"], [1, 2, 3, 6])
        assertEquals(shown["b"], [5])
        for workspace in TrayMenuModel.shared.workspaces { assertEquals(workspace.windowCount, workspace.windows.count) }
    }
}

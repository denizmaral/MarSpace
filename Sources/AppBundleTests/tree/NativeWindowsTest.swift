@testable import AppBundle
import AppKit
import Common
import Testing

/// Which window of MarSpace a native window is. The frames of Terminal were recorded on macOS 27.2 on 2026-12-25: a popped out window, whose first other tab
/// was opened with cmd-t and closed again
@MainActor
@Suite(.serializedGlobally)
struct NativeWindowsTest {
    init() { setUpWorkspacesForTests() }

    private let left = CGRect(x: 0, y: 40, width: 900, height: 1000)
    private let right = CGRect(x: 900, y: 40, width: 900, height: 1000)
    private let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)

    private let alone = CGRect(x: 629, y: 373, width: 1301, height: 897)
    private let withTabBar = CGRect(x: 629, y: 373, width: 1301, height: 939)

    /// An app, and what it and the window server say of its windows. The reading and what follows from it are the ones of the app
    private struct App: NativeWindowSource {
        var windows = NativeWindows()
        var kept: [UInt32: UInt32] = [:]
        /// As the user sees them after a session: a window that was just found has no place while its reading is applied
        private var places: [OpaqueWindowId: NativeWindows.Place] = [:]

        var focusedId: UInt32? = nil
        var listedIds: [UInt32] = []
        /// They exist, and aren't listed
        var behind: Set<UInt32> = []
        var frames: [UInt32: CGRect] = [:]
        /// The window server doesn't have it yet, or not anymore
        var unknownToWindowServer: Set<UInt32> = []
        var tabsCounts: [UInt32: Int] = [:]
        /// The app doesn't answer what it's asked about them
        var silent: Set<UInt32> = []
        var fullscreen: Set<UInt32> = []
        var popups: Set<UInt32> = []
        /// Their session was canceled before MarSpace had them
        var withoutAWindow: Set<UInt32> = []
        var isMouseDown = false
        var isCanceled = false
        /// It hangs, or it's ending
        var isReached = true
        let asked = Asked()

        final class Asked {
            var existence: [UInt32] = []
            var tabBars: [UInt32] = []
            var frames: [UInt32] = []
            var windowServer = 0
        }

        init(_ frames: [UInt32: CGRect], tabsCounts: [UInt32: Int] = [:]) { (self.frames, self.tabsCounts) = (frames, tabsCounts) }

        func focused() throws -> (windowId: UInt32, ax: UInt32)? { if !isReached { throw NoAnswer.notReached }; return focusedId.map { ($0, $0) } }
        func listed() throws -> [(windowId: UInt32, ax: UInt32)] { if !isReached { throw NoAnswer.notReached }; return listedIds.map { ($0, $0) } }
        func exists(_ window: UInt32) -> Bool {
            asked.existence.append(window)
            return behind.contains(window)
        }

        func keep(_ window: UInt32) -> KeptNativeWindow<UInt32> { isMouseDown ? .waitsForTheMouse : .kept(window) }
        func frame(of window: UInt32) -> CGRect? {
            asked.frames.append(window)
            return silent.contains(window) ? nil : frames[window]
        }

        func tabBar(of window: UInt32) -> NativeWindows.TabBar {
            asked.tabBars.append(window)
            return silent.contains(window) ? .init(tabsCount: nil, isInMacosFullscreen: nil) : .init(tabsCount: tabsCounts[window] ?? 0, isInMacosFullscreen: fullscreen.contains(window))
        }

        func framesOfWindowServer() -> [UInt32: CGRect] {
            asked.windowServer += 1
            return frames.filter { !unknownToWindowServer.contains($0.key) }
        }

        func checkGoesOn() throws { if isCanceled { throw CancellationError() } }

        /// A refresh session
        /// - Parameter behind: they still exist
        @MainActor @discardableResult
        mutating func lists(_ listed: [UInt32], behind: Set<UInt32> = [], isLocked: Bool = false, at now: ContinuousClock.Instant = .now) throws -> [NativeWindows.TabChange] {
            (listedIds, self.behind) = (listed, behind)
            var kept = kept
            defer { self.kept = kept }
            let changes = windows.apply(try windows.read(self, &kept, isLocked: isLocked), now: now) { [places] in places[$0] }
            givePlaces()
            return changes
        }

        /// A session asks for the window with the focus before it asks for the windows
        @MainActor
        mutating func focuses(_ id: UInt32, behind: Set<UInt32> = []) throws -> (window: OpaqueWindowId, changes: [NativeWindows.TabChange])? {
            (focusedId, listedIds, self.behind) = (id, [id], behind)
            var kept = kept
            defer { self.kept = kept }
            guard let focused = try windows.readFocused(self, &kept, isLocked: false) else { return nil }
            defer { givePlaces() }
            return windows.focused(focused) { [places] in places[$0] }
        }

        private mutating func givePlaces() {
            places = windows.windows.reduce(into: [:]) { result, window in
                guard let id = windows.nativeId(of: window.key), !withoutAWindow.contains(id) else { return }
                let place: NativeWindows.Place = popups.contains(id) ? .popup : fullscreen.contains(id) ? .inMacosFullscreen : .onTheDesktop
                result[window.key] = window.value == .alive ? place : places[window.key] ?? place
            }
        }

        func window(_ nativeId: UInt32) throws -> OpaqueWindowId { try #require(windows.window(of: nativeId)) }
        /// By native window. nil: it's no window
        func status(_ nativeId: UInt32) -> WindowLifeStatus? {
            windows.window(of: nativeId).flatMap { windows.nativeId(of: $0) == nativeId ? windows.windows[$0] : nil }
        }
    }

    // MARK: No answer

    /// It read as an app without windows: they were collected as closed, and came back as new ones
    @Test func testAnAppThatIsNotReachedKeepsItsWindows() throws {
        var app = App([1: left, 2: right])
        try app.lists([1, 2])
        let (windows, kept) = (app.windows.windows, app.kept)
        app.isReached = false
        #expect(throws: NoAnswer.notReached) { try app.lists([]) }
        #expect(throws: NoAnswer.notReached) { try app.focuses(1) }
        assertEquals(app.windows.windows, windows)
        assertEquals(app.kept, kept)
        app.isReached = true
        try app.lists([1])
        assertEquals(app.windows.windows.count, 1)
    }

    /// It leaves the job as a value: an error in a job that can't be canceled ends MarSpace. A canceled one isn't a missing answer
    @Test func testNoAnswerLeavesAJobAsAValue() throws {
        #expect(throws: NoAnswer.notAllowed) { try NoAnswer.ofJob { throw NoAnswer.notAllowed }.get() }
        #expect(throws: CancellationError.self) { _ = try NoAnswer.ofJob { throw CancellationError() } }
        assertEquals(try NoAnswer.ofJob { 1 }.get(), 1)
    }

    // MARK: Tabs

    /// The new tab was a new window: it got a tile, and the popped out window was behind it
    @Test func testTheFirstTabIsItsWindow() throws {
        var app = App([1: alone, 2: withTabBar], tabsCounts: [2: 2])
        try app.lists([1])
        let window = try app.window(1)
        assertEquals(try app.lists([2], behind: [1]), [.init(window: window, shown: 2, evidence: .tabBar)])
        assertEquals(app.windows.windows, [window: .alive])
        assertEquals(app.windows.nativeId(of: window), 2)
    }

    /// A little beside the window is still in its place, and the window server may not have the new tab yet
    @Test func testANewTabIsWhereTheAppSaysItIs() throws {
        var app = App([1: alone, 2: withTabBar.offsetBy(dx: 1, dy: -1)], tabsCounts: [2: 2])
        app.unknownToWindowServer = [2]
        try app.lists([1])
        assertEquals(try app.lists([2], behind: [1]).map(\.evidence), [.tabBar])
    }

    /// Two windows aren't listed anymore, and only one of them was where the new tab is
    @Test func testANewTabIsTheWindowInItsPlace() throws {
        var app = App([1: left, 2: right, 3: right], tabsCounts: [3: 2])
        try app.lists([1, 2])
        let window = try app.window(2)
        assertEquals(try app.lists([3], behind: [1, 2]), [.init(window: window, shown: 3, evidence: .tabBar)])
        assertEquals(app.status(1), .onHiddenSpace)
    }

    /// The window server still has the closed tab for 60 to 90 ms. MarSpace was started while the window had two tabs, and it doesn't know the other one
    @Test func testTheLastTabButOneIsClosed() throws {
        for isStillThere in [true, false] {
            var app = App([1: alone, 2: withTabBar], tabsCounts: [2: 2])
            try app.lists([2])
            let window = try app.window(2)
            app.unknownToWindowServer = isStillThere ? [] : [2]
            assertEquals(try app.lists([1]), [.init(window: window, shown: 1, evidence: .closed)])
            assertEquals(app.windows.windows, [window: .alive])
        }
    }

    /// The window without a tab bar is resized before the closed tab is gone, and a session follows that
    @Test func testAClosedTabThatStillAnswersIsATab() throws {
        var app = App([1: alone, 2: withTabBar], tabsCounts: [2: 2])
        let now = ContinuousClock.now
        try app.lists([2])
        let window = try app.window(2)
        assertEquals(try app.lists([1], behind: [2], at: now), [])
        assertEquals([1, 2].map(app.status), [.alive, .onHiddenSpace])
        assertEquals(try app.lists([1], at: now + .milliseconds(90)), [.init(window: window, shown: 1, evidence: .closed)])
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// The other window is on another Space, and the user closes it there
    @Test func testAWindowThatIsClosedLaterWasNoTab() throws {
        var app = App([1: left, 2: left])
        let now = ContinuousClock.now
        try app.lists([1])
        try app.lists([2], behind: [1], at: now)
        let other = try app.window(2)
        assertEquals(try app.lists([2], at: now + .seconds(10)), [])
        assertEquals(app.windows.windows, [other: .alive])
    }

    /// The app reports the focus in the new tab before MarSpace knows it. It was registered as a new window: that one got a tile and the focus
    @Test func testANewTabWithTheFocusIsNotANewWindow() throws {
        var app = App([1: alone, 2: withTabBar], tabsCounts: [2: 2])
        try app.lists([1])
        let window = try app.window(1)
        let focused = try #require(try app.focuses(2, behind: [1]))
        assertEquals(focused.window, window)
        assertEquals(focused.changes.map(\.shown), [2])
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// Most sessions ask for the focus of a window that is known, and nobody is asked for the others
    @Test func testTheFocusOfAKnownWindowNeedsNoReading() throws {
        var app = App([1: left, 2: right])
        try app.lists([1, 2])
        app.asked.existence = []
        let (one, focused) = (try app.window(1), try #require(try app.focuses(1, behind: [2])))
        assertEquals(focused.window, one)
        assertEquals(focused.changes, [])
        assertEquals(app.asked.existence, [])
        assertEquals([1, 2].map(app.status), [.alive, .alive])
    }

    /// An app doesn't list every window that can have the focus. It's asked about its windows once
    @Test func testAWindowThatIsntListedCanHaveTheFocus() throws {
        var app = App([1: left])
        try app.lists([1])
        (app.focusedId, app.listedIds) = (7, [1])
        var kept = app.kept
        let focused = try #require(try app.windows.readFocused(app, &kept, isLocked: false))
        #expect(focused.reading != nil)
        #expect(kept[7] != nil)
        let window = app.windows.focused(focused) { _ in .onTheDesktop }.window
        assertEquals(app.windows.window(of: 7), window)
        #expect(try #require(try app.windows.readFocused(app, &kept, isLocked: false)).reading == nil)
    }

    /// The window was moved and resized meanwhile: no frame is asked for
    @Test func testAKnownTabComesBackWhateverItsFrame() throws {
        var app = App([1: left, 2: left], tabsCounts: [1: 2, 2: 2])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1])
        app.frames[2] = screen
        app.asked.windowServer = 0
        assertEquals(try app.lists([1], behind: [2]), [.init(window: window, shown: 1, evidence: .remembered)])
        assertEquals(app.windows.windows, [window: .alive])
        assertEquals(app.asked.windowServer, 0)
    }

    /// E.g. a session after a long time
    @Test func testAKnownTabComesBackWhileOtherWindowsChange() throws {
        var app = App([1: left, 2: left, 5: right, 6: screen], tabsCounts: [1: 2, 2: 2])
        try app.lists([1, 5])
        let window = try app.window(1)
        try app.lists([2, 5], behind: [1])
        assertEquals(try app.lists([1, 6], behind: [2]), [.init(window: window, shown: 1, evidence: .remembered)])
        assertEquals([1, 6].map(app.status), [.alive, .alive])
        assertEquals(app.windows.count, 2)
    }

    /// Nobody asks a tab that isn't shown whether it still exists
    @Test func testATabBehindIsAPartOfItsWindow() throws {
        var app = App([1: left, 2: left], tabsCounts: [2: 2])
        try app.lists([1])
        try app.lists([2], behind: [1])
        #expect(app.windows.isOnlyATab(1))
        #expect(!app.windows.isOnlyATab(2))
        assertEquals(app.windows.window(of: 1), app.windows.window(of: 2)) // E.g. a dialog of that tab
        assertEquals(app.windows.count, 1)
        app.asked.existence = []
        try app.lists([2], behind: [1])
        assertEquals(app.asked.existence, [])
    }

    @Test func testATabDraggedOutIsAWindow() throws {
        var app = App([1: left, 2: left], tabsCounts: [2: 2])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1])
        app.frames[1] = right
        app.tabsCounts = [:]
        assertEquals(try app.lists([1, 2]), [])
        assertEquals(app.windows.nativeId(of: window), 2)
        let draggedOut = try app.window(1)
        assertEquals(app.windows.windows, [window: .alive, draggedOut: .alive])

        // It isn't a tab of that window anymore
        try app.lists([1], behind: [2])
        assertEquals(app.windows.windows, [window: .onHiddenSpace, draggedOut: .alive])
    }

    /// The tab bar tells which of the two windows has the other tabs
    @Test func testTheOtherTabsStayWithTheWindowThatHasATabBar() throws {
        for (withTabs, alone) in [(2, 3), (3, 2)] as [(UInt32, UInt32)] {
            var app = App([1: left, 2: left, 3: left], tabsCounts: [2: 2, 3: 3])
            try app.lists([1])
            try app.lists([2], behind: [1])
            try app.lists([3], behind: [1, 2])
            app.frames[alone] = right
            app.tabsCounts = [withTabs: 2]
            try app.lists([2, 3], behind: [1])
            assertEquals(app.windows.window(of: 1), try app.window(withTabs))
            assertEquals(app.windows.count, 2)
        }
    }

    /// Neither tells, or both do. The other tab is recognized again when it's shown
    @Test func testNobodySaysWhoseTheOtherTabsAre() throws {
        for tabsCounts in [[:], [1: 2, 2: 2]] as [[UInt32: Int]] {
            var app = App([1: left, 2: left, 3: left], tabsCounts: [1: 3])
            try app.lists([1, 2, 3])
            try app.lists([1], behind: [2, 3]) // Merged into the first one
            assertEquals([2, 3].map(app.status), [.backgroundTab, .backgroundTab])
            app.frames[1] = right
            app.tabsCounts = tabsCounts
            try app.lists([1, 2], behind: [3])
            #expect(app.windows.window(of: 3) == nil)
            let window = try app.window(2)
            app.tabsCounts = [3: 2]
            assertEquals(try app.lists([1, 3], behind: [2]), [.init(window: window, shown: 3, evidence: .tabBar)])
        }
    }

    /// The tab is shown when the button goes down, and MarSpace takes no new window before it's up. The window doesn't lose its tile meanwhile
    @Test func testATabClickedWhileTheButtonIsHeld() throws {
        var app = App([1: left, 2: left], tabsCounts: [1: 2, 2: 2])
        try app.lists([1])
        let window = try app.window(1)
        app.isMouseDown = true
        assertEquals(try app.lists([2], behind: [1]), [])
        assertEquals(app.windows.windows, [window: .alive])
        #expect(try app.focuses(2, behind: [1]) == nil)
        app.isMouseDown = false
        assertEquals(try app.lists([2], behind: [1]), [.init(window: window, shown: 2, evidence: .tabBar)])
    }

    /// Only a window that was listed until then can be the one of the tab
    @Test func testAHiddenWindowStaysHiddenWhileTheButtonIsHeld() throws {
        var app = App([1: left, 2: right, 3: left])
        try app.lists([1, 2])
        try app.lists([1], behind: [2])
        app.isMouseDown = true
        try app.lists([1, 3], behind: [2])
        assertEquals([1, 2, 3].map(app.status), [.alive, .onHiddenSpace, nil])
    }

    // MARK: A tab that wasn't recognized

    /// Cmd-t and cmd-n in one reading
    @Test func testANewTabAndANewWindowAtOnce() throws {
        var app = App([1: left, 2: left, 3: right], tabsCounts: [2: 2])
        try app.lists([1])
        let window = try app.window(1)
        assertEquals(try app.lists([3, 2], behind: [1]), [.init(window: window, shown: 2, evidence: .tabBar)])
        assertEquals([1, 2, 3].map(app.status), [nil, .alive, .alive])
        assertEquals(app.windows.count, 2)
    }

    /// The window has no tab bar yet, or the app doesn't say it. The next change of the tabs tells, whichever window is shown then
    @Test func testATabBarThatComesLate() throws {
        for isSilent in [false, true] {
            var app = App([1: left, 2: left])
            app.silent = isSilent ? [2] : []
            try app.lists([1])
            let window = try app.window(1)
            assertEquals(try app.lists([2], behind: [1]), [])
            assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])

            // MarSpace gave the new window a tile, and all tabs are there
            app.frames = [1: right, 2: right]
            app.tabsCounts = [1: 2, 2: 2]
            app.silent = []
            assertEquals(try app.lists([1], behind: [2]), [.init(window: window, shown: 1, evidence: .tabBar)])
            assertEquals(app.windows.windows, [window: .alive])
            assertEquals(try app.lists([2], behind: [1]), [.init(window: window, shown: 2, evidence: .remembered)])
            assertEquals(app.windows.windows, [window: .alive])

            try app.lists([], behind: [2])
            #expect(app.windows.isSettled(2)) // Nothing is in doubt anymore
        }
    }

    /// It takes the place of a tab that wasn't recognized, and so that one is recognized
    @Test func testAMergedWindowInThePlaceOfATabThatWasntRecognized() throws {
        var app = App([1: left, 2: left, 3: left], tabsCounts: [1: 2])
        try app.lists([1, 2])
        let window = try app.window(1)
        try app.lists([1], behind: [2])
        assertEquals(app.status(2), .backgroundTab)
        app.tabsCounts = [2: 3]
        try app.lists([3], behind: [1, 2]) // Its tab bar is late
        try app.lists([2], behind: [1, 3])
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// Like that one, but the app is silent when the user goes back
    @Test func testTheOlderWindowStays() throws {
        var app = App([1: left, 2: left])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1])
        app.silent = [1]
        try app.lists([1], behind: [2])
        app.tabsCounts = [2: 2]
        assertEquals(try app.lists([2], behind: [1]), [.init(window: window, shown: 2, evidence: .tabBar)])
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// The one without a tab bar that the user comes back to is no tab, whatever the other one has later
    @Test func testAWindowWithoutATabBarIsNoTab() throws {
        var app = App([1: left, 2: left])
        try app.lists([1])
        try app.lists([2], behind: [1])
        try app.lists([1], behind: [2])
        app.tabsCounts = [2: 2]
        assertEquals(try app.lists([2], behind: [1]), [])
        assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
    }

    /// The focus can tell it too, before the windows are read
    @Test func testTheFocusInATabThatWasntRecognized() throws {
        var app = App([1: left, 2: left])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1])
        app.tabsCounts = [1: 2]
        assertEquals(try #require(try app.focuses(1, behind: [2])).window, window)
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// The group of the tabs that weren't recognized lives on when the tab that is shown is closed
    @Test func testATabOfAWindowThatWasClosedMeanwhile() throws {
        var app = App([1: left, 2: left, 3: left])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1]) // Its tab bar is late
        app.tabsCounts = [1: 2, 2: 3, 3: 3]
        try app.lists([3], behind: [1, 2])
        try app.lists([2], behind: [1, 3])
        try app.lists([1], behind: [3]) // Tab 2 is closed
        assertEquals(app.windows.windows, [window: .alive])
        assertEquals(try app.lists([3], behind: [1]).last, .init(window: window, shown: 3, evidence: .tabBar))
        assertEquals(app.windows.windows, [window: .alive])
    }

    /// The tab of the older window was closed while a new tab and a new window opened. One of its other tabs is shown now: the window that has a place stays
    @Test func testTheWindowThatIsStillThereStays() throws {
        var app = App([1: left, 2: left, 3: left, 4: right], tabsCounts: [1: 2, 2: 2, 3: 2])
        try app.lists([1])
        try app.lists([2], behind: [1])
        app.unknownToWindowServer = [2]
        try app.lists([3, 4], behind: [1])
        let window = try app.window(3)
        try app.lists([1, 4], behind: [3])
        assertEquals(app.windows.window(of: 1), window)
        assertEquals([1, 4].map(app.status), [.alive, .alive])
        assertEquals(app.windows.count, 2)
    }

    /// The session was canceled before the windows that it found had their places
    @Test func testTheDoubtWaitsForTheRegistration() throws {
        var app = App([1: left, 2: left])
        try app.lists([1])
        let window = try app.window(1)
        app.withoutAWindow = [2]
        try app.lists([2], behind: [1])
        try app.lists([2], behind: [1])
        app.tabsCounts = [1: 2]
        assertEquals(try app.lists([1], behind: [2]), [.init(window: window, shown: 1, evidence: .tabBar)])
    }

    /// What the user does with the window in front, each in one reading
    private enum Step: String, CaseIterable {
        case newTab, newTabWithALateTabBar, nextTab, previousTab, newWindow
        case closeTab, closeTabThatIsForgotten, closeTabThatStillAnswers
        /// All that at once: a new window, the tab is closed and forgotten, and there is a new one
        case newWindowAndAnotherTab
        case dragTheTabOut, mergeTheNextWindow, toggleFullscreen, goToTheNextWindow
        /// A command ends in the next window, which is on another Space, and its tab is closed
        case aTabOfTheNextWindowIsClosed
    }

    /// The windows of an app as the user sees them, and the app that MarSpace asks
    private struct Desk {
        struct Group {
            var tabs: [UInt32]
            var shown: UInt32
            var place: CGRect
            var isInFullscreen = false
        }

        var app = App([:])
        private let isTabBarShownInFullscreen: Bool
        private(set) var groups: [Group] = []
        private var last: UInt32 = 0
        private var now = ContinuousClock.now
        private var front: Group {
            get { groups[0] }
            set { groups[0] = newValue }
        }

        @MainActor init(_ steps: [Step], isTabBarShownInFullscreen: Bool) throws {
            self.isTabBarShownInFullscreen = isTabBarShownInFullscreen
            newGroup()
            try session()
            for step in steps { #expect(try take(step)) }
        }

        private mutating func newId() -> UInt32 {
            last += 1
            return last
        }

        private mutating func newGroup(_ tab: UInt32? = nil) {
            let tab = tab ?? newId()
            groups.append(Group(tabs: [tab], shown: tab, place: CGRect(x: 100 * CGFloat(tab), y: 40, width: 900, height: 1000)))
        }

        private mutating func newTab() {
            front.shown = newId()
            front.tabs.append(front.shown)
        }

        /// The tab beside it is shown
        private mutating func remove(_ tab: UInt32, from group: Int) {
            groups[group].tabs.removeAll { $0 == tab }
            if let beside = groups[group].tabs.last { groups[group].shown = beside }
        }

        /// A window in macOS fullscreen has a Space of its own
        @MainActor mutating func session(isTabBarLate: Bool = false, closing: Set<UInt32> = []) throws {
            now += closing.isEmpty ? .seconds(10) : .milliseconds(10)
            (app.tabsCounts, app.fullscreen) = ([:], [])
            for group in groups {
                for tab in group.tabs { app.frames[tab] = group.isInFullscreen ? CGRect(x: 0, y: 0, width: 1800, height: 1169) : group.place }
                if group.tabs.count > 1, !group.isInFullscreen || isTabBarShownInFullscreen { app.tabsCounts[group.shown] = group.tabs.count }
                if group.isInFullscreen { app.fullscreen.formUnion(group.tabs) }
            }
            if isTabBarLate { app.tabsCounts[front.shown] = nil }
            let listed = front.isInFullscreen ? [front.shown] : groups.filter { !$0.isInFullscreen }.map(\.shown)
            try app.lists(listed, behind: Set(groups.flatMap(\.tabs)).subtracting(listed).union(closing), at: now)
        }

        /// - Returns: false: there is nothing to do it with
        @MainActor mutating func take(_ step: Step) throws -> Bool {
            let (shown, hasTabs, hasOthers) = (front.shown, front.tabs.count > 1, groups.count > 1)
            switch step {
                case .newTab, .newTabWithALateTabBar: newTab()
                case .nextTab, .previousTab:
                    guard hasTabs, let index = front.tabs.firstIndex(of: shown) else { return false }
                    front.shown = front.tabs[(index + (step == .nextTab ? 1 : front.tabs.count - 1)) % front.tabs.count]
                case .newWindow: if front.isInFullscreen { return false } else { newGroup() }
                case .closeTab, .closeTabThatIsForgotten, .closeTabThatStillAnswers:
                    if !hasTabs { return false }
                    remove(shown, from: 0)
                    if step == .closeTabThatIsForgotten { app.unknownToWindowServer.insert(shown) }
                    if step == .closeTabThatStillAnswers { try session(closing: [shown]) }
                case .newWindowAndAnotherTab:
                    if !hasTabs || front.isInFullscreen { return false }
                    remove(shown, from: 0)
                    app.unknownToWindowServer.insert(shown)
                    newGroup()
                    newTab()
                case .dragTheTabOut:
                    if !hasTabs || front.isInFullscreen { return false }
                    remove(shown, from: 0)
                    newGroup(shown)
                case .mergeTheNextWindow:
                    if !hasOthers || front.isInFullscreen || groups[1].isInFullscreen { return false }
                    front.tabs += groups.remove(at: 1).tabs
                case .toggleFullscreen: front.isInFullscreen.toggle()
                case .goToTheNextWindow:
                    if !hasOthers { return false }
                    groups.append(groups.removeFirst())
                case .aTabOfTheNextWindowIsClosed:
                    if !hasOthers || groups[1].tabs.count < 2 || groups[1].isInFullscreen == false && !front.isInFullscreen { return false }
                    remove(groups[1].shown, from: 1)
            }
            try session(isTabBarLate: step == .newTabWithALateTabBar)
            return true
        }

        @MainActor private mutating func goEverywhereTwice() throws {
            for _ in 0 ..< 2 * groups.count {
                groups.append(groups.removeFirst())
                for tab in front.tabs {
                    front.shown = tab
                    try session()
                }
            }
        }

        /// The windows of MarSpace that the tabs of each window are
        private var windows: [Set<OpaqueWindowId?>] { groups.map { Set($0.tabs.map(app.windows.window(of:))) } }
        private var isAWindowLost: Bool { Set(windows.flatMap(\.self)).count < groups.count || app.windows.count < groups.count }
        private var isAWindowTooMany: Bool { windows.contains { $0.count > 1 } || app.windows.count > groups.count }

        /// nil: the tabs of each window are one window of MarSpace, and no other one is
        @MainActor mutating func whatIsWrong() throws -> String? {
            try goEverywhereTwice()
            if isAWindowLost { return "a window is lost" }
            if !isAWindowTooMany { return nil }
            // What is in doubt in fullscreen is decided on the desktop
            for i in groups.indices { groups[i].isInFullscreen = false }
            try session()
            try goEverywhereTwice()
            return isAWindowLost ? "a window is lost on the desktop" : isAWindowTooMany ? "a window too many" : nil
        }
    }

    /// Whatever is missed at first: when the user was in every tab twice, the tabs of a window are one window, and no two windows are one
    @Test(arguments: [
        [], [.newTabWithALateTabBar], [.newTab, .newTab, .toggleFullscreen], [.newTab, .newTab, .dragTheTabOut],
        [.newTabWithALateTabBar, .newTabWithALateTabBar, .toggleFullscreen],
        [.newWindow, .newTab, .toggleFullscreen, .goToTheNextWindow, .toggleFullscreen], // Two windows in fullscreen, one has tabs
    ] as [[Step]], [true, false])
    private func testEveryWayLeadsToTheWindowsOfTheUser(_ start: [Step], isTabBarShownInFullscreen: Bool) throws {
        var (ways, failed): (Int, [String]) = (0, [])
        func go(_ desk: Desk, _ steps: [Step]) throws {
            ways += 1
            var end = desk
            if let problem = try end.whatIsWrong() { failed.append("\(problem): \(steps.map(\.rawValue))") }
            if steps.count == start.count + 3 { return }
            for step in Step.allCases {
                var next = desk
                if try next.take(step) { try go(next, steps + [step]) }
            }
        }
        try go(try Desk(start, isTabBarShownInFullscreen: isTabBarShownInFullscreen), start)
        #expect(failed.isEmpty, "\(failed.count) of \(ways), e.g. \(failed.prefix(5))")
        #expect(ways > 200, "\(ways)")
    }

    /// Two windows were in the same place, and both are listed now
    @Test func testTwoWindowsThatAreListedAreTwoWindows() throws {
        var app = App([1: left, 2: left])
        try app.lists([1])
        try app.lists([2], behind: [1])
        try app.lists([1, 2])
        app.asked.tabBars = []
        assertEquals(try app.lists([1]), [])
        assertEquals([1, 2].map(app.status), [.alive, nil])
        assertEquals(app.asked.tabBars, [])
    }

    /// The first one may be a tab of either, until it's listed too
    @Test func testADoubtAboutThreeWindows() throws {
        var app = App([1: left, 2: left, 3: left])
        try app.lists([1])
        try app.lists([2], behind: [1])
        try app.lists([3], behind: [1, 2])
        try app.lists([2, 3], behind: [1])
        try app.lists([], behind: [1, 2, 3])
        assertEquals([1, 2, 3].map(app.windows.isSettled), [false, false, false])
        for _ in 0 ..< 2 { try app.lists([1, 2, 3]) }
        try app.lists([], behind: [1, 2, 3])
        assertEquals([1, 2, 3].map(app.windows.isSettled), [true, true, true])

        app = App([1: left, 2: left, 3: left])
        try app.lists([1])
        try app.lists([2], behind: [1])
        try app.lists([3], behind: [1, 2])
        try app.lists([1, 2], behind: [3]) // The second one has no tab bar: the third one can only be a tab of the first one
        try app.lists([], behind: [1, 2, 3])
        assertEquals([1, 2, 3].map(app.windows.isSettled), [false, true, false])
    }

    /// It's no tab of any window, whatever is in doubt about the one before it
    @Test func testNothingIsInDoubtAboutAWindowWithoutATabBar() throws {
        var app = App([1: left, 2: left, 3: left])
        try app.lists([1])
        try app.lists([2], behind: [1])
        try app.lists([3], behind: [1, 2])
        app.silent = [2]
        try app.lists([2], behind: [1, 3])
        try app.lists([3], behind: [1, 2])
        try app.lists([], behind: [1, 2, 3])
        assertEquals([1, 2, 3].map(app.windows.isSettled), [false, false, true])
    }

    // MARK: Merged windows

    /// Window 2 was merged into the tabs of window 1, which got a tab bar. It has a place of its own until its tab is shown there
    @Test func testAMergedWindowIsATab() throws {
        var app = App([1: left, 2: right, 3: right])
        try app.lists([1, 2, 3])
        let (window, other) = (try app.window(1), try app.window(3))
        app.frames[1] = CGRect(x: 0, y: 40, width: 900, height: 1036)
        app.frames[2] = left
        app.tabsCounts = [1: 2]
        assertEquals(try app.lists([1, 3], behind: [2]), [])
        assertEquals(app.status(2), .backgroundTab)

        assertEquals(try app.lists([2, 3], behind: [1]), [.init(window: window, shown: 2, evidence: .remembered)])
        assertEquals(app.windows.windows, [window: .alive, other: .alive])
    }

    @Test func testAMergedWindowThatIsDraggedOutAgainIsTheSameWindow() throws {
        var app = App([1: left, 2: left], tabsCounts: [1: 2])
        try app.lists([1, 2])
        let merged = try app.window(2)
        try app.lists([1], behind: [2])
        assertEquals(app.status(2), .backgroundTab)
        try app.lists([1, 2])
        assertEquals(app.windows.window(of: 2), merged)
        assertEquals(app.status(2), .alive)
    }

    /// "Merge All Windows": the tabs of the merged window come along
    @Test func testTheTabsOfAMergedWindowComeAlong() throws {
        var app = App([1: left, 2: left, 3: left], tabsCounts: [1: 2, 2: 2, 3: 2])
        try app.lists([1, 2])
        let window = try app.window(1)
        app.frames[1] = right
        try app.lists([1, 3], behind: [2]) // Window 2 has the tabs 2 and 3
        app.frames[1] = left
        try app.lists([1], behind: [3])
        assertEquals(try app.lists([2], behind: [1, 3]), [.init(window: window, shown: 2, evidence: .remembered)])
    }

    // MARK: Windows that look like tabs

    /// A window without a menu bar above it and without gaps has the corner and the width of the screen, and so has the window in macOS fullscreen
    @Test func testAFullscreenWindowIsntATabOfTheTileAbove() throws {
        let above = CGRect(x: 0, y: 0, width: 1800, height: 580)
        var app = App([1: above, 2: screen], tabsCounts: [2: 3])
        try app.lists([1])
        app.fullscreen = [2]
        assertEquals(try app.lists([2], behind: [1]), [])
        assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
    }

    /// All windows in macOS fullscreen are in the same place. MarSpace was started while the first one was shown, and it doesn't know the other one
    @Test func testTwoWindowsInFullscreenStayApart() throws {
        for tabsCounts in [[:], [1: 2]] as [[UInt32: Int]] { // The tabs of the first one say nothing about the other one
            var app = App([1: screen, 2: screen], tabsCounts: tabsCounts)
            app.fullscreen = [1, 2]
            try app.lists([1])
            for _ in 0 ..< 2 {
                assertEquals(try app.lists([2], behind: [1]), [])
                assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
                assertEquals(try app.lists([1], behind: [2]), [])
                assertEquals([1, 2].map(app.status), [.alive, .onHiddenSpace])
            }
            assertEquals(app.windows.count, 2)
        }
    }

    /// The same with tabs in both: nothing tells the other window from a new tab. They are one window until both are listed. The other way around, a new tab that
    /// is opened in fullscreen would be a window too many, and that happens more often
    @Test func testTwoWindowsWithTabsInFullscreenAreTakenForOneUntilBothAreListed() throws {
        var app = App([1: screen, 2: screen], tabsCounts: [1: 2, 2: 3])
        app.fullscreen = [1, 2]
        try app.lists([1])
        try app.lists([2], behind: [1])
        assertEquals(app.windows.count, 1)
        app.fullscreen = []
        try app.lists([1, 2])
        assertEquals([1, 2].map(app.status), [.alive, .alive])
    }

    /// Both have tabs. One goes to macOS fullscreen, and the user goes back to the desktop
    @Test func testWindowsWithTabsStayApartWhenOneIsInFullscreen() throws {
        let above = CGRect(x: 0, y: 0, width: 1800, height: 580)
        var app = App([1: above, 2: right], tabsCounts: [1: 2, 2: 3])
        try app.lists([1, 2])
        app.frames[2] = screen
        app.fullscreen = [2]
        try app.lists([2], behind: [1])
        assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
        assertEquals(try app.lists([1], behind: [2]), [])
        assertEquals([1, 2].map(app.status), [.alive, .onHiddenSpace])
        assertEquals(try app.lists([2], behind: [1]), [])
        assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
    }

    @Test func testAWindowElsewhereOrOfAnotherWidthIsNoTab() throws {
        for elsewhere in [left.offsetBy(dx: 10, dy: 0), left.offsetBy(dx: 0, dy: 10), left.insetBy(dx: 5, dy: 0).offsetBy(dx: -5, dy: 0)] {
            var app = App([1: left, 2: elsewhere], tabsCounts: [2: 3])
            try app.lists([1, 2])
            try app.lists([2], behind: [1])
            assertEquals([1, 2].map(app.status), [.onHiddenSpace, .alive])
        }
    }

    /// The windows of the workspaces that aren't shown wait in the same corner of the screen
    @Test func testHiddenWindowsOfOneWidthStayApart() throws {
        let inTheCorner = [623, 771, 945].map { CGRect(x: 2559, y: 1565, width: 839, height: $0) }
        var app = App([1: inTheCorner[0], 2: inTheCorner[1], 3: inTheCorner[2]])
        try app.lists([1, 2, 3])
        try app.lists([3], behind: [1, 2])
        assertEquals([1, 2, 3].map(app.status), [.onHiddenSpace, .onHiddenSpace, .alive])
        assertEquals(try app.lists([1, 2, 3]), [])
        assertEquals(app.windows.count, 3)
    }

    /// The window that an app shows only while its window goes fullscreen: a popup has no place to hand over, and no tabs
    @Test func testAWindowWithoutAPlaceHasNoTabs() throws {
        var app = App([1: left, 2: left], tabsCounts: [2: 2])
        app.popups = [1]
        try app.lists([1])
        assertEquals(try app.lists([2]), [])

        for popup in [1, 2] as [UInt32] {
            app = App([1: left, 2: left], tabsCounts: [2: 2])
            app.popups = [popup]
            try app.lists([1, 2])
            try app.lists([2], behind: [1])
            assertEquals(app.status(1), .onHiddenSpace)
            assertEquals(try app.lists([1], behind: [2]), [])
        }

        app = App([1: left, 2: left])
        app.popups = [2]
        try app.lists([1])
        try app.lists([2], behind: [1])
        app.tabsCounts = [1: 2]
        assertEquals(try app.lists([1], behind: [2]), [])
        assertEquals([1, 2].map(app.status), [.alive, .onHiddenSpace])
    }

    /// A maximized window goes to a Space that isn't shown, and the other one has no tab bar
    @Test func testAWindowThatGoesToAHiddenSpaceWithTheSameFrameIsNoTab() throws {
        var app = App([1: left, 2: left])
        try app.lists([1, 2])
        try app.lists([1], behind: [2])
        assertEquals(app.status(2), .onHiddenSpace)
        try app.lists([1])
        assertEquals(app.windows.count, 1)
    }

    /// Nothing tells the closed window from a tab, once the window server forgot it. The next window of the app gets its place if it opens in the same moment
    @Test func testAWindowThatOpensWhenAnotherOneIsClosedGetsItsPlace() throws {
        var app = App([1: left, 2: right])
        try app.lists([1])
        let window = try app.window(1)
        app.unknownToWindowServer = [1]
        assertEquals(try app.lists([2]), [.init(window: window, shown: 2, evidence: .closed)])

        // Not if it's known where it was, or if it still exists
        for (isKnown, behind) in [(true, []), (false, [1])] as [(Bool, Set<UInt32>)] {
            app = App([1: left, 2: right])
            try app.lists([1])
            app.unknownToWindowServer = isKnown ? [] : [1]
            assertEquals(try app.lists([2], behind: behind), [])
        }
        // Nor if there are others that it could be
        app = App([1: left, 2: right, 3: screen])
        try app.lists([1])
        app.unknownToWindowServer = [1]
        assertEquals(try app.lists([2, 3]), [])
        try app.lists([], behind: [2, 3])
        #expect([2, 3].allSatisfy(app.windows.isSettled)) // It had no other tabs: nothing is in doubt
    }

    // MARK: The other windows

    /// The Space of another app in macOS fullscreen is shown: the app lists nothing, and nobody has to be asked. A tab is a tab all the time
    @Test func testTheWindowsOfTheDesktopAreOnAHiddenSpace() throws {
        var app = App([1: left, 2: left, 3: right], tabsCounts: [1: 2])
        try app.lists([1, 2, 3])
        try app.lists([1, 3], behind: [2])
        let asked = app.asked.windowServer
        try app.lists([], behind: [1, 2, 3])
        assertEquals([1, 2, 3].map(app.status), [.onHiddenSpace, .backgroundTab, .onHiddenSpace])
        try app.lists([1, 3], behind: [2])
        assertEquals([1, 2, 3].map(app.status), [.alive, .backgroundTab, .alive])
        assertEquals(app.asked.windowServer, asked)
    }

    /// A window on another macOS Space for long: the window server is asked once, not in every refresh session, and no tab bar is looked for
    @Test func testNobodyIsAskedWhileNoWindowGoesAway() throws {
        var app = App([1: left, 2: right, 3: screen])
        try app.lists([1, 2])
        for _ in 0 ..< 3 { try app.lists([1], behind: [2]) }
        try app.lists([1, 3], behind: [2])
        assertEquals(app.status(2), .onHiddenSpace)
        assertEquals([app.asked.windowServer, app.asked.frames.count, app.asked.tabBars.count], [1, 1, 0])
    }

    /// The window in macOS fullscreen is left, and the many windows of the desktop are listed again: nothing could follow from looking at them
    @Test func testTheWindowsThatComeBackArentLookedAt() throws {
        let desktop = Array(UInt32(2) ... 13)
        var app = App([1: screen].merging(desktop.map { ($0, screen) }) { $1 })
        try app.lists([1] + desktop)
        app.fullscreen = [1]
        try app.lists([1], behind: Set(desktop))
        app.asked.frames = []
        try app.lists(desktop, behind: [1])
        assertEquals(app.asked.frames, [])
        assertEquals(app.windows.count, 13)
    }

    /// A window that is closed isn't behind one that was there before
    @Test func testOnlyANewWindowIsLookedAtWhenAnotherOneIsClosed() throws {
        var app = App([1: left, 2: right, 3: left])
        try app.lists([1, 2])
        try app.lists([1, 3])
        assertEquals(app.asked.frames, [3])
    }

    /// The session that read the new tab was canceled: MarSpace doesn't know it, though the app was asked for it before
    @Test func testATabOfACanceledSessionIsStillATab() throws {
        var app = App([1: alone, 2: withTabBar], tabsCounts: [2: 2])
        try app.lists([1])
        (app.listedIds, app.behind) = ([2], [1])
        var kept = app.kept
        _ = try app.windows.read(app, &kept, isLocked: false)
        app.kept = kept
        assertEquals(try app.lists([2], behind: [1]).map(\.evidence), [.tabBar])
    }

    /// The windows stay as they were, and nothing is asked anymore
    @Test func testACanceledReadingChangesNothing() throws {
        var app = App([1: alone, 2: withTabBar])
        try app.lists([1])
        app.isCanceled = true
        #expect(throws: CancellationError.self) { try app.lists([2], behind: [1]) }
        assertEquals(app.kept, [1: 1])
        assertEquals(app.asked.windowServer, 0)
        assertEquals(app.status(1), .alive)

        app = App([1: alone])
        app.isCanceled = true
        #expect(throws: CancellationError.self) { try app.lists([1]) }
        assertEquals(app.kept, [:])
    }

    /// The app lists nothing while the screen is locked. The windows are the same afterwards, and so are their tabs
    @Test func testTheWindowsAreTheSameAfterTheScreenWasLocked() throws {
        var app = App([1: left, 2: left], tabsCounts: [1: 2, 2: 2])
        try app.lists([1])
        let window = try app.window(1)
        try app.lists([2], behind: [1])
        app.asked.existence = []
        try app.lists([], isLocked: true)
        assertEquals(app.asked.existence, [])
        assertEquals(app.windows.windows, [window: .onHiddenSpace])
        try app.lists([]) // Not noticed: the windows seem to be closed
        assertEquals(app.windows.count, 0)
        try app.lists([2])
        assertEquals(app.windows.windows, [window: .alive])
        try app.lists([1], behind: [2])
        assertEquals(app.windows.windows, [window: .alive])
    }

    // MARK: What the app says

    /// The roles of the children of a Terminal window, as recorded
    @Test func testTheTabsOfAWindowAreCounted() {
        func window(_ children: [[String: Any]], isFullscreen: Bool = false) -> [String: Json] {
            Json.newOrDieRecursive(["AXRole": kAXWindowRole, "AXChildren": children, "AXFullScreen": isFullscreen] as [String: Any]).asDictOrDie
        }
        let (content, button): ([String: Any], [String: Any]) = (["AXRole": kAXSplitGroupRole], ["AXRole": kAXButtonRole])
        let tabBar: [String: Any] = ["AXRole": kAXTabGroupRole, "AXTabs": [["AXRole": kAXRadioButtonRole], ["AXRole": kAXRadioButtonRole]]]
        assertEquals(window([content, tabBar, button]).tabBar, .init(tabsCount: 2, isInMacosFullscreen: false))
        assertEquals(window([content, button]).tabBar, .init(tabsCount: 0, isInMacosFullscreen: false))
        assertEquals(window([button], isFullscreen: true).tabBar, .init(tabsCount: 0, isInMacosFullscreen: true))
        assertEquals(["AXRole": Json.string(kAXWindowRole)].tabBar, .init(tabsCount: nil, isInMacosFullscreen: nil))
        // A child that doesn't say what it is can be the tab bar: it was "no tab bar", and the tab stayed a window of its own
        let silent: [String: Json] = ["AXChildren": .array([.object(["AXRole": .noAnswer])]), "AXFullScreen": .bool(false)]
        assertEquals(silent.tabBar, .init(tabsCount: nil, isInMacosFullscreen: nil))
    }
}

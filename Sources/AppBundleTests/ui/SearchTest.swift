@testable import AppBundle
import Common
import Foundation
import HotKey
import Testing

/// What is found, and what stands first
@MainActor
@Suite(.serializedGlobally)
struct SearchTest {
    init() { setUpWorkspacesForTests() }

    private let picture = {
        func window(_ id: UInt64, _ app: String) -> WindowPicture { WindowPicture(id: OpaqueWindowId(id), appName: app) }
        return DeskPicture(workspaces: [
            WorkspacePicture(name: "M", isEffectivelyEmpty: false, windows: [window(1, "Mail"), window(2, "Calendar")]),
            WorkspacePicture(name: "T", isFocused: true, isVisible: true, isEffectivelyEmpty: false, windows: [window(3, "Terminal"), window(4, "Safari")], frontToBack: [3, 4]),
            WorkspacePicture(name: "E", isEffectivelyEmpty: true),
        ])
    }()

    private let titles: [OpaqueWindowId: String] = [1: "Inbox", 2: "December", 3: "swift build", 4: "Résumé – Marks & Spencer"]

    private func targets(_ query: String, recent: [OpaqueWindowId] = [], _ settings: Settings? = nil) -> [Search.Target] {
        let search = if let settings { Search(picture, titles: titles, recent: recent, settings) } else { Search(picture, titles: titles, recent: recent) }
        return search.found(by: query, limit: 5).map(\.target)
    }

    /// ↩ right away goes back to the window before: the one that has the focus isn't offered
    @Test func testTheLastUsedWindowsBeforeAnythingIsTyped() {
        assertEquals(targets("", recent: [3, 2, 4]), [.window(2), .window(4), .window(1)])
        assertEquals(targets(" "), [.window(1), .window(2), .window(4)]) // Nothing had the focus yet: in the order of the workspaces
    }

    /// One letter is the name of a workspace
    @Test func testTheNameItselfIsFirst() {
        assertEquals(targets("m"), [.workspace("M"), .window(1), .window(4), .window(2), .window(3)])
        assertEquals(targets("e").first, .workspace("E")) // An empty one too
    }

    /// A workspace is also found by the apps on it
    @Test func testWhatBeginsWithItIsBeforeWhatHasItInside() {
        assertEquals(targets("ter"), [.window(3), .workspace("T")])
        assertEquals(targets("cal"), [.window(2), .workspace("M")])
        assertEquals(targets("in"), [.window(1), .window(3), .workspace("T")]) // Inbox, then Term-in-al
        assertEquals(targets("ma"), [.window(1), .window(4), .workspace("M")]) // Mail, Marks, the workspace with Mail
    }

    /// By words of the title and the app in any order, without accents, and by the workspace
    @Test func testEachWordHasToBeThere() {
        assertEquals(targets("spencer resume"), [.window(4)])
        assertEquals(targets("safari workspace t"), [.window(4), .workspace("T")])
        assertEquals(targets("safari inbox"), [])
    }

    @Test func testTheWindowFindsSettingsShortcutsAndRulesToo() {
        var settings = Settings()
        settings.modes[0].shortcuts = [Settings.Shortcut(chord: KeyChord([.option], .b), actions: [.balanceSizes])]
        settings.windowRules = [Settings.WindowRule(condition: .init(appBundleId: "com.example.zebra"), actions: [.moveWindowToWorkspace("M")])]
        assertEquals(targets("balance", settings), [.shortcut(settings.modes[0].shortcuts.ids[0])])
        assertEquals(targets("zebra", settings), [.rule(settings.windowRules.ids[0])])
        assertEquals(targets("follows the mouse", settings), [.setting(.focusFollowsMouse)])
        assertEquals(targets("gaps", settings), [.setting(.gapsBetweenWindows), .setting(.gapsAtTheEdges), .setting(.noGapsAroundSingleWindow)]) // By their heading
        assertEquals(targets("balance"), []) // They aren't on the desk
    }
}

/// A search while it's open
@MainActor
@Suite(.serializedGlobally)
struct SearchModelTest {
    private let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
        for id in 1 ... 3 { _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer).focusWindow() }
        Desk.shared.takePicture()
    }

    @Test func testTheArrowsGoAroundAndTypingBeginsAtTheFirst() {
        var opened: [Search.Target] = []
        let model = SearchModel(.desk) { opened.append($0) }
        let (first, last) = (model.found.first?.target, model.found.last?.target)
        #expect(first != last)
        model.step(-1)
        assertEquals(model.chosen(of: model.found)?.target, last)
        model.step(1)
        assertEquals(model.chosen(of: model.found)?.target, first)
        model.step(1)
        model.query = "workspace a"
        assertEquals(model.chosen(of: model.found)?.target, model.found.first?.target)
        model.openChosen()
        assertEquals(opened, [.workspace("a")])
        model.query = "nothing has this"
        model.step(1)
        model.openChosen()
        assertEquals(opened.count, 1)
    }

    /// The settings allow the same keys twice, and both are found
    @Test func testTheArrowsPassTwoShortcutsWithTheSameKeys() {
        let chord = KeyChord([.option], .b)
        var settings = Settings()
        settings.modes[0].shortcuts = [
            Settings.Shortcut(chord: chord, actions: [.balanceSizes]), Settings.Shortcut(chord: chord, actions: [.balanceSizes, .pin(.on)]),
            Settings.Shortcut(chord: KeyChord([.option], .c), actions: [.balanceSizes]),
        ]
        var opened: [Search.Target] = []
        let model = SearchModel(.everything(SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }))) { opened.append($0) }
        model.query = "balance"
        let shortcuts = settings.modes[0].shortcuts.ids.map(Search.Target.shortcut)
        assertEquals(model.found.map(\.target), shortcuts)
        for _ in shortcuts {
            model.openChosen()
            model.step(1)
        }
        assertEquals(opened, shortcuts)
    }

    /// The shortcut opens it, and closes it again
    @Test func testTheCommandOpensAndClosesIt() async {
        defer { SearchPanel.shared.close() }
        testParseSingleCommandSucc("search", SearchCmdArgs(rawArgs: []))
        let command = Action.search.command.cmdOrDie
        _ = await command.run(.defaultEnv, .emptyStdin)
        #expect(SearchPanel.shared.model != nil)
        _ = await command.run(.defaultEnv, .emptyStdin)
        #expect(SearchPanel.shared.model == nil)
    }

    /// ↩ in the window: the settings are in the window itself
    @Test func testTheWindowGoesToWhatWasFound() throws {
        let store = SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in })
        let model = WindowModel(store: store)
        model.toggleSearch()
        let search = try #require(model.search)
        search.query = "open at login"
        search.openChosen()
        assertEquals(model.place, .behavior)
        #expect(model.search == nil)
        model.toggleSearch()
        try #require(model.search).query = "focus left"
        try #require(model.search).openChosen()
        assertEquals(model.place, .shortcuts)
        assertEquals(model.keyboard.open, .chord(KeyChord([.control, .option], .leftArrow)))
    }
}

/// The titles come from the apps, for as long as somebody shows them
@MainActor
@Suite(.serializedGlobally)
struct DeskTitlesTest {
    private let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
    }

    private func window(_ id: UInt64, _ app: TestApp) -> TestWindow { TestWindow.new(id: OpaqueWindowId(id), parent: workspace.rootTilingContainer, app: app) }

    /// Until the apps have told `count` titles
    private func wait(for count: Int) async throws {
        for _ in 0 ..< 200 where Desk.shared.titles.count != count { try await Task.sleep(for: .milliseconds(5)) }
        assertEquals(Desk.shared.titles.count, count)
    }

    @Test func testAWindowThatJoinsGetsItsTitleAndOneThatLeavesIsForgotten() async throws {
        let app = TestApp(pid: 1)
        let first = window(1, app)
        Desk.shared.takePicture()
        do {
            let watch = Desk.shared.watchTitles()
            try await wait(for: 1)
            let second = window(2, app)
            Desk.shared.takePicture()
            try await wait(for: 2)
            assertEquals(Desk.shared.titles, [1: "TestWindow(1)", 2: "TestWindow(2)"])
            assertEquals([first, second].map(\.titleReadsForTest), [1, 1]) // The first one isn't asked again
            second.unbindFromParent()
            Desk.shared.takePicture()
            assertEquals(Desk.shared.titles, [1: "TestWindow(1)"])
            withExtendedLifetime(watch) {}
        }
        Desk.shared.takePicture()
        assertEquals(Desk.shared.titles, [:]) // Nobody shows them anymore
    }

    /// The menu bar item draws from the picture alone
    @Test func testAWatchOfThePlacesAsksForNoTitle() async throws {
        let window = window(1, TestApp(pid: 1))
        let watch = Desk.shared.watch(.focused, pixels: CGSize(width: 10, height: 10))
        try await Task.sleep(for: .milliseconds(30))
        assertEquals(window.titleReadsForTest, 0)
        withExtendedLifetime(watch) {}
    }

    /// The titles of the others are there meanwhile
    @Test func testAHungAppKeepsOnlyItsOwnTitles() async throws {
        let hung = TestApp(pid: 1)
        hung.beforeATitleForTest = { try await Task.sleep(for: .seconds(10)) }
        _ = (window(1, hung), window(2, TestApp(pid: 2)))
        Desk.shared.takePicture()
        let watch = Desk.shared.watchTitles()
        try await wait(for: 1)
        assertEquals(Desk.shared.titles, [2: "TestWindow(2)"])
        withExtendedLifetime(watch) {}
    }

    @Test func testTheLastUsedWindowIsTheFirstAcrossWorkspaces() {
        let app = TestApp(pid: 1)
        let here = [window(1, app), window(2, app)]
        let there = TestWindow.new(id: 3, parent: Workspace.get(byName: "b").rootTilingContainer, app: app)
        for window in [here[0], there, here[1]] {
            _ = window.focusWindow()
            Desk.shared.takePicture()
        }
        assertEquals(Array(Desk.shared.recentWindows.prefix(3)), [2, 3, 1])
        there.unbindFromParent()
        _ = here[0].focusWindow()
        Desk.shared.takePicture()
        assertEquals(Desk.shared.recentWindows, [1, 2])
    }
}

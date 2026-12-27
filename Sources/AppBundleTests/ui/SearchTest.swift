@testable import AppBundle
import AppKit
import Common
import HotKey
import class SwiftUI.NSHostingView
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
        return search.found(by: query, limit: 5, prices: FullDesk.prices).map(\.target)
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

/// What a shortcut or a rule can do, in the same search
@MainActor
@Suite(.serializedGlobally)
struct ActionSearchTest {
    init() { setUpWorkspacesForTests() }

    private let settings = {
        var settings = Settings()
        settings.modes = [.init(name: mainModeId, shortcuts: [.init(chord: KeyChord([.option], .b), actions: [.balanceSizes]), .init(chord: KeyChord([.option], .c), actions: [.closeWindow, .search])])]
        settings.workspaceShortcuts.goTo = [.control]
        settings.workspaces.persistent = ["1", "T"]
        return settings
    }()

    private func search(_ context: ActionContext = .shortcut, previous: Action? = nil) -> Search {
        let keys = settings.compile().shortcuts.chords(ofActionsInMode: mainModeId)
        return Search(actionsFor: context, settings, workspaces: ["1", "T"], keys: keys, previous: previous)
    }

    private func actions(_ query: String, _ context: ActionContext = .shortcut) -> [Action] {
        search(context).found(by: query, limit: .max, prices: FullDesk.prices).map(\.target).compactMap { if case .action(let action) = $0 { action } else { nil } }
    }

    /// What the first start sets is found with its keys
    @Test func testTheDefaultShortcutsHaveTheirKeys() {
        let keys = Settings.defaults.compile().shortcuts.chords(ofActionsInMode: mainModeId)
        let sizes = ActionKind.resize.offeredActions(modes: [], workspaces: [], context: .shortcut)
        assertEquals(sizes.prefix(2), [.resize(.smart, .add(Action.step)), .resize(.smart, .subtract(Action.step))])
        assertEquals(sizes.prefix(2).map { keys[$0] }, [KeyChord([.control, .option], .equal), KeyChord([.control, .option], .minus)])
    }

    /// One of each kind, in sections, to look through
    @Test func testBeforeAnythingIsTyped() {
        let all = search().found(by: "", limit: .max, prices: FullDesk.prices)
        assertEquals(all.map(\.title), ActionKind.sections.flatMap(\.kinds).map(\.title))
        assertEquals(all.compactMap(\.section), ActionKind.sections.map(\.title))
        assertEquals(all.first?.section, ActionKind.sections.first?.title)
        assertEquals(Set(all.map(\.target)).count, all.count)
    }

    /// Typed, it's already set
    @Test func testWhatItIsSetToIsFoundByItsName() {
        assertEquals(actions("focus left").first, .focus(.left))
        assertEquals(actions("workspace t").prefix(3), [.workspace("T"), .moveWindowToWorkspace("T"), .summonWorkspace("T")]) // Before all that begins with t: "to"
        assertEquals(actions("minimize").first, .minimizeWindow)
        assertEquals(actions("bring back").first, .unminimizeWindow)
        assertEquals(actions("louder"), []) // Nobody calls it that here
        assertEquals(actions("volume").filter { ActionKind($0) == .volume }, [.volume(.up), .volume(.down), .volume(.toggleMute)])
        assertEquals(actions("resize").prefix(2), [.resize(.smart, .add(50)), .resize(.smart, .subtract(50))]) // By its kind
        assertEquals(actions("move-node-to-workspace"), [.moveWindowToWorkspace("1"), .moveWindowToWorkspace("T")]) // By its command
        assertEquals(actions("fullscreen", .event).prefix(2), [.enterFullscreen(.marSpace), .enterFullscreen(.macOSNative)])
    }

    /// Who types the command line of something that is offered gets that, not the line: only what is offered has values to set, and is repeated while its
    /// keys are held
    @Test func testEachIsFoundByItsWholeCommandLine() {
        let offered = ActionKind.allCases.flatMap { $0.offeredActions(modes: [mainModeId], workspaces: ["1", "T"], context: .shortcut) }
        #expect([.balanceSizes, .resize(.smart, .add(50)), .summonWorkspace("T")].allSatisfy(offered.contains))
        for action in offered where action != .custom("") { // Its line is still to be written
            let found = actions(action.commandLine)
            assertEquals(found.first, action, additionalMsg: action.commandLine)
            #expect(!found.contains(.custom(action.commandLine)), "\(action.commandLine)")
        }
    }

    @Test func testATypoFindsItToo() {
        assertEquals(actions("focsu lfet").first, .focus(.left))
        assertEquals(actions("minimze").first, .minimizeWindow)
    }

    /// Whoever adds a shortcut sees that there is one. Not for the first of several things that a key does, and not for a kind that has many
    @Test func testTheKeysThatDoItAlready() {
        func keys(_ query: String) -> String? { search().found(by: query, limit: 1, prices: FullDesk.prices).first?.keys }
        assertEquals(keys("balance"), "⌥B")
        assertEquals(keys("go to workspace t"), KeyLabels.symbols(KeyChord([.control], .t))) // Also if it goes back
        assertEquals(keys("close the window"), "")
        let kinds = search().found(by: "", limit: .max, prices: FullDesk.prices)
        assertEquals(kinds.first { $0.title == ActionKind.balanceSizes.title }?.keys, "⌥B")
        assertEquals(kinds.first { $0.title == ActionKind.workspace.title }?.keys, "")
    }

    /// It keeps what is set, unless another one is chosen
    @Test func testWhatIsReplacedStandsForItsKind() {
        let targets = search(previous: .toggleWorkspace("T")).found(by: "", limit: .max, prices: FullDesk.prices).map(\.target)
        #expect(targets.contains(.action(.toggleWorkspace("T"))))
        #expect(!targets.contains(.action(.workspace("1"))))
        #expect(targets.contains(.action(.custom("workspace --auto-back-and-forth T"))))
    }
}

/// What can be done right away, in the search over all apps
@MainActor
@Suite(.serializedGlobally)
struct CommandSearchTest {
    private let workspace: Workspace

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
        for id in 1 ... 3 {
            _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer).focusWindow()
            Desk.shared.takePicture()
        }
    }

    private let bothWays = KeyChord([.option], .p)
    private let toT = KeyChord([.control, .shift], .t)
    private let resizeMode = KeyChord([.option], .r)

    private var settings: Settings {
        var settings = Settings()
        settings.workspaces.persistent = ["1", "T"]
        settings.workspaceShortcuts.goTo = [.control]
        settings.workspaceShortcuts.moveWindowTo = nil
        settings.modes = [
            .init(name: mainModeId, shortcuts: [
                .init(chord: KeyChord([.option], .b), actions: [.balanceSizes]), .init(chord: bothWays, actions: [.popOut(.toggle), .pin(.toggle)]),
                .init(chord: toT, actions: [.moveWindowToWorkspaceAndFollow("T")]), .init(chord: resizeMode, actions: [.enterMode("resize")]),
                .init(chord: KeyChord([.option], .n), actions: [.custom("exec-and-forget open -a Notes")]), .init(chord: KeyChord([.option], .s), actions: [.search]),
                .init(chord: KeyChord([.option], .u), actions: [.reloadSettings]),
            ]),
            .init(name: "resize", shortcuts: [.init(chord: KeyChord([], .escape), actions: [.enterMode(mainModeId)])]),
        ]
        return settings
    }

    private func search(mode: String = mainModeId) -> Search {
        let picture = DeskPicture(workspaces: ["1", "T"].map { WorkspacePicture(name: $0, isFocused: $0 == "1", isEffectivelyEmpty: true) })
        return Search(picture, titles: [:], recent: [], settings.compile().shortcuts, modes: settings.modes.map(\.name), mode: mode, windowsAboveTheCommands: 7)
    }

    private func first(_ query: String, mode: String = mainModeId) -> (title: String, keys: String, target: Search.Target)? {
        search(mode: mode).found(by: query, limit: 1, prices: FullDesk.prices).first.map { ($0.title, $0.keys, $0.target) }
    }

    /// Who forgot the keys finds them by what they do
    @Test func testACommandIsFoundWithItsKeys() throws {
        #expect(try #require(first("balance")) == ("Balance the sizes", "⌥B", .binding(KeyChord([.option], .b))))
        #expect(try #require(first("focus left")) == ("Focus left", "", .run(.focus(.left))))
        #expect(try #require(first("t")) == ("Workspace T", KeyLabels.symbols(KeyChord([.control], .t)), .workspace("T")))
    }

    /// It says what its keys do, not what is offered in their place
    @Test func testAShortcutOfTheUserIsShownAsItIs() throws {
        #expect(try #require(first("window to workspace t")) == ("Move the window to workspace T and go there", KeyLabels.symbols(toT), .binding(toT)))
        #expect(try #require(first("pop the window out or back in, then")) == ("Pop the window out or back in, then pin or unpin the window", "⌥P", .binding(bothWays)))
        assertEquals(first("open notes")?.keys, "⌥N")
        assertEquals(first("reload")?.keys, "⌥U")
        assertEquals(search().found(by: "window to workspace t", limit: .max, prices: FullDesk.prices).count { $0.title.hasPrefix("Move the window to workspace T") }, 1)
    }

    /// The last used windows, then what can be done, in sections
    @Test func testTheCommandsAreThereToLookThrough() {
        let all = search().found(by: "", limit: .max, prices: FullDesk.prices)
        assertEquals(all.compactMap(\.section), ActionKind.sections.map(\.title) + ["Other shortcuts"])
        assertEquals(Set(all.map(\.target)).count, all.count)
        let titles = all.map(\.title)
        #expect(titles.contains("Focus left") && titles.contains("Balance the sizes") && titles.contains("Pop the window out or back in, then pin or unpin the window"))
        assertEquals(titles.filter { $0.contains("workspace T") || $0.contains("workspace 1") }, []) // One for each workspace would fill the list
        #expect(!titles.contains(ActionKind.search.title)) // The user is in it
        let model = SearchModel(.desk(SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }), mode: mainModeId)) { _ in }
        assertEquals(model.found.prefix(3).map(\.section), ["Windows", nil, "Focus"])
        assertEquals(model.chosen(of: model.found)?.target, .window(2)) // ↩ right away goes back
    }

    /// One sees that there is more than windows, however many are open. With one window more there would be nothing of the commands
    @Test func testTheFirstCommandIsInSightBelowTheWindows() throws {
        for id in 4 ... 20 {
            _ = TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer).focusWindow()
            Desk.shared.takePicture()
        }
        let all = SearchModel(.desk(SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }), mode: mainModeId)) { _ in }.found
        let first = try #require(all.firstIndex { $0.section == ActionKind.sections[0].title })
        let windows = Array(all.prefix(first))
        assertEquals(windows.count, SearchView.windowsAboveTheCommands)
        // How high the list is, against one that ends with these windows
        func rises(_ windows: [Search.Entry]) -> Bool { SearchView.height(of: windows + all[first...]).0 > SearchView.height(of: windows).0 }
        #expect(rises(windows))
        #expect(!rises(windows + [windows[1]]))
    }

    /// The keys of another mode do nothing now
    @Test func testTheKeysAreThoseOfTheMode() {
        assertEquals(first("resize mode")?.target, .binding(resizeMode))
        assertEquals(first("main mode")?.target, nil) // One is in it
        assertEquals(first("main mode", mode: "resize")?.keys, "⎋")
        assertEquals(first("balance", mode: "resize")?.keys, "")
    }

    /// No command line is typed here: "close" is the beginning of a title like any other word, and ↩ goes to the window, it closes none
    @Test func testACommandLineIsAWordLikeAnyOther() {
        let window = WindowPicture(id: 1, appName: "Pinterest")
        let picture = DeskPicture(workspaces: [WorkspacePicture(name: "1", isEffectivelyEmpty: false, windows: [window])])
        let search = Search(
            picture, titles: [1: "Close encounters"], recent: [], settings.compile().shortcuts, modes: settings.modes.map(\.name), mode: mainModeId, windowsAboveTheCommands: 7,
        )
        for (line, action) in [("close", Action.closeWindow), ("pin", .pin(.toggle))] {
            assertEquals(action.commandLine, line)
            assertEquals(search.found(by: line, limit: 1, prices: FullDesk.prices).map(\.target), [.window(1)], additionalMsg: line)
        }
    }

    /// Everything that is offered to a shortcut can be done here: a new kind of action needs no change of the search
    @Test func testNoKindIsForgotten() {
        let targets = search().found(by: "", limit: .max, prices: FullDesk.prices).map(\.target) + ActionKind.allCases.flatMap { search().found(by: $0.title, limit: .max, prices: FullDesk.prices).map(\.target) }
        let kinds = Set(targets.compactMap { target -> ActionKind? in
            switch target {
                case .run(let action): ActionKind(action)
                case .binding(let chord): settings.compile().shortcuts.winner(chord, inMode: mainModeId)?.actions.first.map(ActionKind.init)
                default: nil
            }
        })
        assertEquals(Set(ActionKind.allCases).subtracting(kinds), [.workspace, .search]) // On the desk, and where one is
    }

    /// Not only the first one: who looked for "float" found how to pin a floating window, and nothing that makes one float
    @Test func testEveryChoiceOfACommandIsThere() {
        let targets = Set(search().found(by: "", limit: .max, prices: FullDesk.prices).map(\.target))
        let layouts = Action.LayoutOption.allCases.filter { $0 != .floating && $0 != .tiling } // One for both, below
        let choices: [Action] = [.layout([.floating, .tiling])] + layouts.map { .layout([$0]) } + WorkspaceLayout.allCases.map { .workspaceLayout([$0]) }
            + MouseTarget.allCases.map(Action.moveMouse) + [.width, .height].flatMap { side in Action.SizeShare.allCases.map { .resizeThrough(side, [$0]) } }
            + ResizeCmdArgs.Dimension.allCases.flatMap { [.resize($0, .add(Action.step)), .resize($0, .subtract(Action.step))] }
        assertEquals(choices.filter { !targets.contains(.run($0)) }, [])
    }

    /// ↩ does the first one. Who wants a window to float doesn't mean the workspace, or all the others
    @Test(arguments: [
        ("float", Action.layout([.floating, .tiling])), ("floating", .layout([.floating, .tiling])), ("floating window", .layout([.floating, .tiling])),
        ("float window", .layout([.floating, .tiling])), ("window floating", .layout([.floating, .tiling])), ("tile the window", .layout([.floating, .tiling])),
        ("workspace layout floating", .workspaceLayout([.floating])), ("floating workspace", .workspaceLayout([.floating])), ("scrolling", .workspaceLayout([.scrolling])),
        ("tile all", .tileFloatingWindows), ("pin", .pin(.toggle)), ("pop out", .popOut(.toggle)),
        ("fullscreen", .fullscreen(.marSpace)), ("full screen", .fullscreen(.marSpace)), ("macos fullscreen", .fullscreen(.macOSNative)),
        ("accordion", .layout([.accordion])), ("horizontal", .layout([.horizontal])), ("tiles accordion", .layout([.tiles, .accordion])),
        ("width half", .resizeThrough(.width, [.half])), ("height two thirds", .resizeThrough(.height, [.twoThirds])), ("width full", .resizeThrough(.width, [.full])),
        ("grow the width", .resize(.width, .add(Action.step))), ("mouse monitor", .moveMouse(.monitorLazyCenter)), ("balance", .balanceSizes), ("focus left", .focus(.left)),
    ]) func testTheFirstOneIsWhatIsMeant(query: String, action: Action) {
        let picture = DeskPicture(workspaces: ["1", "T"].map { WorkspacePicture(name: $0, isFocused: $0 == "1", isEffectivelyEmpty: true) })
        let search = Search(picture, titles: [:], recent: [], Settings().compile().shortcuts, modes: [mainModeId], mode: mainModeId, windowsAboveTheCommands: 7)
        assertEquals(search.found(by: query, limit: 1, prices: FullDesk.prices).map(\.target), [.run(action)])
    }

    /// The one that has the focus, not its workspace. And back
    @Test func testOnlyTheWindowFloats() async throws {
        let window = try #require(globalFocus.windowOrNil)
        let tiled = workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId)
        try choose("float", .defaults)
        try await wait { window.isFloating }
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), tiled.filter { $0 != window.windowId })
        assertEquals(workspace.workspaceLayout, .tiling)
        try choose("float", .defaults)
        try await wait { !window.isFloating }
        assertEquals(Set(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId)), Set(tiled))
    }

    /// ↩ on the first one that is found, over all apps
    private func choose(_ query: String, _ settings: Settings) throws {
        SearchPanel.shared.toggle(SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }))
        let model = try #require(SearchPanel.shared.model)
        model.query = query
        model.openChosen()
        #expect(SearchPanel.shared.model == nil)
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0 ..< 200 where !isDone() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isDone())
    }

    /// Not only the first thing that its keys do
    @Test func testAShortcutDoesAllThatItsKeysDo() async throws {
        var settings = Settings()
        settings.modes[0].shortcuts = [.init(chord: bothWays, actions: [.focus(.left), .focus(.left)])]
        try choose("focus left, then", settings)
        try await wait { globalFocus.windowOrNil?.windowId == 1 }
    }

    /// The same session as the one of the keys: the next window of the app goes there too
    @Test func testAWindowThatIsMovedMakesTheRuleOfItsApp() async throws {
        let store = SettingsStore.shared
        store.update { $0.windowRules = [] }
        defer { store.update { $0.windowRules = [] } }
        _ = Workspace.get(byName: "T")
        Desk.shared.takePicture()
        try choose("window to workspace t", Settings.defaults)
        try await wait { !store.settings.windowRules.isEmpty }
        assertEquals(store.settings.windowRules.map(\.actions), [[.moveWindowToWorkspace("T")]])
    }

    /// For the window that has the focus, by its keys or without
    @Test(arguments: [("focus left", true), ("focus the previous window", false)])
    func testReturnDoesIt(query: String, hasKeys: Bool) async throws {
        SearchPanel.shared.toggle(SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }))
        defer { SearchPanel.shared.close() }
        let model = try #require(SearchPanel.shared.model)
        model.query = query
        assertEquals(model.found.first?.keys.isEmpty, !hasKeys)
        assertEquals(globalFocus.windowOrNil?.windowId, 3)
        model.openChosen()
        #expect(SearchPanel.shared.model == nil)
        for _ in 0 ..< 200 where globalFocus.windowOrNil?.windowId == 3 { try await Task.sleep(for: .milliseconds(5)) }
        assertEquals(globalFocus.windowOrNil?.windowId, 2)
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

    /// With the commands a search takes half of what a key may take. In the real view, which nobody sees: it drew what was found and searched
    /// again to scroll there
    @Test func testAKeySearchesOnce() async throws {
        setUpWorkspacesForTests() // No windows: their titles come when they come, and it searches again with them
        Desk.shared.takePicture()
        let model = SearchModel(.desk(SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }), mode: mainModeId)) { _ in }
        let host = NSHostingView(rootView: SearchView(model: model))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        func searches(_ key: () -> Void) async throws -> Int {
            let before = model.searches
            key()
            for _ in 0 ..< 10 { // Until all is drawn that follows from it
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(10))
            }
            return model.searches - before
        }
        _ = try await searches {} // It opens
        for query in ["f", "fo", "focus", "terminla"] { try await assertEquals(searches { model.query = query }, 1) }
        _ = try await searches { model.query = "focus" }
        try await assertEquals(searches { model.step(1) }, 1)
        try await assertEquals(searches { model.openChosen() }, 1)
    }

    @Test func testTheArrowsGoAroundAndTypingBeginsAtTheFirst() {
        var opened: [Search.Target] = []
        let model = SearchModel(.desk(SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }), mode: mainModeId)) { opened.append($0) }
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

    /// A command line is one too, but only if nothing begins with what was typed
    @Test func testACommandLineIsFoundAsItIs() {
        var opened: [Search.Target] = []
        let store = SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in })
        let model = SearchModel(.actions(store, .shortcut, mode: mainModeId, previous: .balanceSizes)) { opened.append($0) }
        assertEquals(model.chosen(of: model.found)?.target, .action(.balanceSizes)) // What is replaced
        model.query = "exec-and-forget open -a Terminal"
        model.openChosen()
        assertEquals(opened, [.action(.custom("exec-and-forget open -a Terminal"))])
        model.query = "fullscreen"
        #expect(!model.found.contains { $0.target == .action(.custom("fullscreen")) })
        model.query = "no-such-command"
        assertEquals(model.found.count, 0)
        assertEquals(Desk.shared.titles, [:]) // No app is asked for its titles
    }

    /// Who types a whole command line that is right made no slip, whatever is close to it: "pin on" to "Swap" and "window". A slip in a value
    /// can be a command line too, so what is close to it stays below
    @Test(arguments: ["pin on", "workspace foo", "workspace code", "mode foo", "mode mian"])
    func testACommandLineIsBeforeWhatIsCloseToIt(line: String) {
        var opened: [Search.Target] = []
        let store = SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in })
        let model = SearchModel(.actions(store, .shortcut, mode: mainModeId, previous: nil)) { opened.append($0) }
        model.query = line
        #expect(model.found.count > 1)
        assertEquals(model.found.count { $0.target == .action(.custom(line)) }, 1)
        model.openChosen()
        assertEquals(opened, [.action(.custom(line))])
    }

    /// It's what is replaced already. Two with the same id would both be drawn as chosen, and the arrow keys would get stuck between them
    @Test(arguments: ["exec-and-forget open -a Terminal", "workspace --auto-back-and-forth T", "pin on"])
    func testACommandLineThatIsReplacedIsThereOnce(line: String) {
        let store = SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in })
        let model = SearchModel(.actions(store, .shortcut, mode: mainModeId, previous: .custom(line))) { _ in }
        for typed in [line, line + " "] {
            model.query = typed
            assertEquals(model.found.first?.target, .action(.custom(line)))
            assertEquals(Set(model.found.map(\.id)).count, model.found.count)
        }
    }

    /// Only a shortcut and a rule can have one: over all apps it would run right away
    @Test func testACommandLineIsNothingToGoTo() {
        let store = SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in })
        for scope in [SearchModel.Scope.desk(store, mode: mainModeId), .everything(store)] {
            let model = SearchModel(scope) { _ in }
            model.query = "exec-and-forget open -a Terminal"
            assertEquals(model.found.map(\.title), [])
        }
    }

    /// The keys that are recorded would never reach the field
    @Test func testASearchEndsTheRecording() {
        let model = WindowModel(store: SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }))
        model.keyboard.record(.look)
        model.toggleSearch()
        assertEquals(model.keyboard.recording, nil)
        model.toggleSearch()
        var chosen: Action? = nil
        model.chooseAction(for: .shortcut) { chosen = $0 }
        model.search?.query = "balance"
        model.search?.openChosen()
        assertEquals(chosen, .balanceSizes)
        #expect(model.search == nil)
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

/// The titles come from the apps, for as long as somebody shows them. The ids of the windows that are asked are only here: an answer to an earlier test may come late,
/// and it's known by the id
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
        let first = window(9001, app)
        Desk.shared.takePicture()
        do {
            let watch = Desk.shared.watchTitles()
            try await wait(for: 1)
            let second = window(9002, app)
            Desk.shared.takePicture()
            try await wait(for: 2)
            assertEquals(Desk.shared.titles, [9001: "TestWindow(9001)", 9002: "TestWindow(9002)"])
            assertEquals([first, second].map(\.titleReadsForTest), [1, 1]) // The first one isn't asked again
            second.unbindFromParent()
            Desk.shared.takePicture()
            assertEquals(Desk.shared.titles, [9001: "TestWindow(9001)"])
            withExtendedLifetime(watch) {}
        }
        Desk.shared.takePicture()
        assertEquals(Desk.shared.titles, [:]) // Nobody shows them anymore
    }

    /// The menu bar item draws from the picture alone
    @Test func testAWatchOfThePlacesAsksForNoTitle() async throws {
        let window = window(9001, TestApp(pid: 1))
        let watch = Desk.shared.watch(.focused, pixels: CGSize(width: 10, height: 10))
        try await Task.sleep(for: .milliseconds(30))
        assertEquals(window.titleReadsForTest, 0)
        withExtendedLifetime(watch) {}
    }

    /// The titles of the others are there meanwhile
    @Test func testAHungAppKeepsOnlyItsOwnTitles() async throws {
        let hung = TestApp(pid: 1)
        hung.beforeATitleForTest = { try await Task.sleep(for: .seconds(10)) }
        _ = (window(9001, hung), window(9002, TestApp(pid: 2)))
        Desk.shared.takePicture()
        let watch = Desk.shared.watchTitles()
        try await wait(for: 1)
        assertEquals(Desk.shared.titles, [9002: "TestWindow(9002)"])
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

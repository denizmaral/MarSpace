import AppKit
@testable import AppBundle
import Common
import HotKey
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowControllerTest {
    private let defaults: UserDefaults

    init() throws {
        setUpWorkspacesForTests()
        _ = NSApplication.shared // The window tells the app that it has no Dock icon anymore
        let suite = "WindowControllerTest"
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func controller(_ settings: AppBundle.Settings = .defaults, runWindowRule: @escaping @MainActor (UUID) async -> Void = { _ in }) -> WindowController {
        WindowController(store: SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }, runWindowRule: runWindowRule), defaults: defaults)
    }

    /// The window and its views exist only while it's open: nothing holds them after it's closed (they were most of the memory of
    /// MarSpace, which runs all day)
    @Test func testTheWindowAndItsViewsAreReleasedWhenItsClosed() async throws {
        let controller = controller()
        weak let window = controller.makeWindow()
        weak let model = controller.model
        weak let content = window?.contentView
        window?.layoutIfNeeded() // The views are built
        #expect(window != nil && model != nil && content != nil)

        window?.close()
        for _ in 0 ..< 100 where window != nil || model != nil || content != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(controller.window == nil && controller.model == nil)
        #expect(window == nil)
        #expect(model == nil)
        #expect(content == nil)

        // And it's built again when it's opened the next time
        weak let second = controller.makeWindow()
        #expect(second != nil && controller.model != nil)
        second?.close()
        for _ in 0 ..< 100 where second != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(second == nil)
    }

    @Test func testItOpensWhereItWasClosed() throws {
        let first = controller()
        let window = first.makeWindow()
        try #require(first.model).go(to: .look)
        window.close()
        let second = controller()
        second.makeWindow()
        assertEquals(second.model?.place, .look)
        second.window?.close()
    }

    /// A rule runs on the open windows once it's left, and closing the window leaves it
    @Test func testAChangedRuleRunsWhenTheWindowCloses() async throws {
        var ran: [UUID] = []
        var settings = AppBundle.Settings()
        settings.windowRules = [AppBundle.Settings.WindowRule(actions: [.balanceSizes])]
        let controller = controller(settings) { ran.append($0) }
        let window = controller.makeWindow()
        let model = try #require(controller.model)
        let rule = settings.windowRules.ids[0]
        model.show(rule: rule)
        model.store.update { $0.windowRules[id: rule]?.actions = [.pin(.on)] }
        window.close()
        for _ in 0 ..< 100 where ran.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        assertEquals(ran, [rule])
    }

    /// The keys of the window come before the views, but what is typed into a field is text
    @Test func testKeysAreTypedIntoAField() throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        Desk.shared.takePicture()
        let controller = controller()
        let window = controller.makeWindow()
        defer { window.close() }
        let model = try #require(controller.model)
        func press(_ characters: String, _ keyCode: UInt16) throws {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode,
            )))
        }
        let field = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        try press("a", 0)
        #expect(model.open(Desk.shared.picture) == nil)
        assertEquals(field.string, "a")
        window.makeFirstResponder(nil)
        try press("a", 0)
        assertEquals(model.open(Desk.shared.picture)?.name, "a")
        window.makeFirstResponder(field)
        try press("\u{1b}", 53) // Escape leaves the workspace, also from a field
        #expect(model.open(Desk.shared.picture) == nil)
    }

    /// The keys that were pressed opened something of macOS: MarSpace has its shortcuts back
    @Test func testARecordingEndsWhenAnotherWindowGetsTheKeyboard() throws {
        let controller = controller()
        let window = controller.makeWindow()
        defer { window.close() }
        let model = try #require(controller.model)
        model.keyboard.record(.look)
        #expect(areHotkeysPaused)
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        assertEquals(model.keyboard.recording, nil)
        #expect(!areHotkeysPaused)
    }

    /// The Edit menu and ⌘Z
    @Test func testAChangeInTheWindowCanBeUndone() throws {
        let controller = controller()
        let window = controller.makeWindow()
        let store = try #require(controller.model).store
        let gap = store.settings.appearance.gaps.innerHorizontal
        store.update("Change Gap") { $0.appearance.gaps.innerHorizontal = gap + 5 }
        window.undoManager?.undo()
        assertEquals(store.settings.appearance.gaps.innerHorizontal, gap)
        window.close()
    }
}

/// Which key is which, whatever else is held or locked
@MainActor
@Suite
struct WindowKeyTest {
    private func key(_ key: Key, _ modifiers: KeyChord.Modifiers = [], _ characters: String? = nil, _ flags: NSEvent.ModifierFlags = []) -> WindowKey? {
        WindowKey(.chord(KeyChord(modifiers, key)), WorkspaceKey(characters: characters, flags))
    }

    @Test func testKeys() throws {
        assertEquals(WindowKey(.cancel, nil), .escape)
        assertEquals(key(.leftArrow), .left)
        assertEquals(key(.return), .return)
        guard case .workspace(let workspace)? = key(.z, [], "y") else { throw "It's no workspace" }
        #expect(workspace.means("Y")) // What it types, not where it is
        assertEquals(key(.k, .command, "k", .command), nil)
        assertEquals(key(.k, .option, "k", .option), nil)
        assertEquals(key(.leftArrow, .option), nil)
        assertEquals(WindowKey(.unknown, nil), nil)
    }
}

/// The events of a keyboard: what a modifier key makes of a letter is up to the keyboard layout
@MainActor
@Suite
struct WorkspaceKeyTest {
    private func key(_ characters: String, ignoringModifiers: String, _ modifiers: NSEvent.ModifierFlags) throws -> WorkspaceKey? {
        WorkspaceKey(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: ignoringModifiers, isARepeat: false, keyCode: 0,
        )))
    }

    /// Option-G is © on a Swiss German keyboard, and Shift makes a capital letter
    @Test(arguments: [("g", "g", []), ("G", "G", .shift), ("G", "G", .capsLock), ("©", "g", .option)] as [(String, String, NSEvent.ModifierFlags)])
    func testTheKeyOfAWorkspace(characters: String, ignoringModifiers: String, modifiers: NSEvent.ModifierFlags) throws {
        let key = try #require(try key(characters, ignoringModifiers: ignoringModifiers, modifiers))
        #expect(key.means("G") && key.means("g") && !key.means("©"))
        assertEquals(key.hasOption, modifiers == .option)
    }

    /// ⌘Q quits, ⌃ is for the shortcuts of MarSpace, fn for those of macOS
    @Test(arguments: [.command, .control, [.control, .option], .function] as [NSEvent.ModifierFlags])
    func testAShortcutIsNoKeyOfAWorkspace(modifiers: NSEvent.ModifierFlags) throws {
        #expect(try key("q", ignoringModifiers: "q", modifiers) == nil)
    }
}

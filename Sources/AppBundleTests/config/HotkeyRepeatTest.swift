@testable import AppBundle
import Common
import HotKey
import Testing

/// A shortcut can repeat while its keys are held (Hyprland's `binde`): resizing in steps is what it's for
@MainActor
@Suite(.serializedGlobally)
struct HotkeyRepeatTest {
    init() { setUpWorkspacesForTests() }

    @Test func testRepeatsUntilTheKeysAreReleased() async throws {
        var checks = 0
        var runs = 0
        try await repeatWhileHeld(delay: .milliseconds(1), interval: .milliseconds(1), isHeld: { checks += 1; return checks <= 3 }, action: { runs += 1 })
        assertEquals(runs, 3)
    }

    /// The release of the hotkey cancels the repeat: also before the first repetition
    @Test func testAShortPressDoesntRepeat() async {
        var runs = 0
        let task = Task.startUnstructured { @MainActor in
            try await repeatWhileHeld(delay: .seconds(60), interval: .milliseconds(1), isHeld: { true }, action: { runs += 1 })
        }
        await Task.yield()
        task.cancel()
        _ = await task.result
        assertEquals(runs, 0)
    }

    @Test func testCanceledBetweenTheRepetitions() async {
        var runs = 0
        var task: Task<(), any Error>? = nil
        task = Task.startUnstructured { @MainActor in
            try await repeatWhileHeld(delay: .milliseconds(1), interval: .milliseconds(1), isHeld: { true }, action: {
                runs += 1
                if runs == 2 { task?.cancel() } // Released during the second run: it's finished, nothing follows
            })
        }
        _ = await task?.result
        assertEquals(runs, 2)
    }

    /// Shortcuts that make the window bigger or smaller repeat, unless the user says otherwise. The others don't, unless
    /// the user says so
    @Test func testWhichShortcutsRepeat() {
        func shortcut(_ actions: [Action], repeats: Bool? = nil) -> Settings.Shortcut {
            Settings.Shortcut(chord: KeyChord([.control, .option], .f1), actions: IdentifiedList(actions), repeatsWhileHeld: repeats)
        }
        assertEquals(shortcut([.resize(.smart, .add(50))]).keyRepeat, .always)
        assertEquals(shortcut([.resize(.width, .subtract(50))]).keyRepeat, .always)
        assertEquals(shortcut([.resize(.width, .set(800))]).keyRepeat, .never) // The same size again
        assertEquals(shortcut([.resize(.smart, .add(50)), .enterMode(mainModeId)]).keyRepeat, .never)
        assertEquals(shortcut([.focus(.left)]).keyRepeat, .never)
        assertEquals(shortcut([]).keyRepeat, .never)
        assertEquals(shortcut([.resize(.smart, .add(50))], repeats: false).keyRepeat, .never)
        assertEquals(shortcut([.focus(.left)], repeats: true).keyRepeat, .always)
        assertEquals(shortcut([.move(.left)]).keyRepeat, .ofFloatingWindow)
        assertEquals(shortcut([.move(.left), .resize(.smart, .add(50))]).keyRepeat, .never)
        assertEquals(shortcut([.move(.left)], repeats: false).keyRepeat, .never)
    }

    /// Asked at every repetition: a tile that got the focus while the keys are held stays where it is
    @Test func testAMoveRepeatsOnlyWhileAFloatingWindowHasTheFocus() {
        var settings = Settings()
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [Settings.Shortcut(chord: KeyChord([.option], .h), actions: [.move(.left)])])]
        config.modes = settings.compile().config.modes
        let workspace = Workspace.get(byName: name)
        let tile = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        #expect(floating.focusWindow())
        #expect(repeatingBinding("alt-h") != nil)
        #expect(tile.focusWindow())
        #expect(repeatingBinding("alt-h") == nil)
    }

    /// Off again is what it was before, also where that isn't "never"
    @Test func testTheSwitchLeavesNothingBehind() {
        var move = Settings.Shortcut(chord: KeyChord([.option], .h), actions: [.move(.left)])
        move.isAlwaysRepeated = true
        assertEquals(move.keyRepeat, .always)
        move.isAlwaysRepeated = false
        assertEquals(move.keyRepeat, .ofFloatingWindow)
        var resize = Settings.Shortcut(chord: KeyChord([.option], .h), actions: [.resize(.smart, .add(50))])
        resize.isAlwaysRepeated = false
        assertEquals(resize.keyRepeat, .never)
        resize.isAlwaysRepeated = true
        assertEquals(resize.repeatsWhileHeld, nil)
    }

    @Test func testTheBindingKnowsThatItRepeats() {
        var settings = Settings()
        settings.workspaceShortcuts = .init(goTo: nil, moveWindowTo: nil)
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: [
            Settings.Shortcut(chord: KeyChord([.option], .equal), actions: [.resize(.smart, .add(50))]),
            Settings.Shortcut(chord: KeyChord([.option], .h), actions: [.focus(.left)]),
        ])]
        let bindings = settings.compile().config.modes[mainModeId]?.bindings
        assertEquals(bindings?["alt-equal"]?.keyRepeat, .always)
        assertEquals(bindings?["alt-h"]?.keyRepeat, .never)
    }
}

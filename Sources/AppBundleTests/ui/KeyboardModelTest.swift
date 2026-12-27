@testable import AppBundle
import AppKit
import Common
import Foundation
import HotKey
import Testing

/// What a click on the drawn keyboard and a press on the real one do to the page, and to the shortcuts
@MainActor
@Suite(.serializedGlobally)
final class KeyboardModelTest {
    private let store: SettingsStore
    private let undoManager = UndoManager()
    private let model: KeyboardModel
    private var pauses: [Bool] { recorder.pauses }
    private let recorder = Recorder()

    @MainActor
    private final class Recorder { var pauses: [Bool] = [] }

    private static let controlOption: KeyChord.Modifiers = [.control, .option]
    private let a = KeyChord([.control, .option], .a)

    init() {
        setUpWorkspacesForTests()
        var settings = Settings()
        settings.workspaces.persistent = ["1", "2"]
        settings.modes = [
            Settings.BindingMode(name: mainModeId, shortcuts: [Settings.Shortcut(chord: KeyChord(Self.controlOption, .a), actions: [.closeWindow])]),
            Settings.BindingMode(name: "resize", shortcuts: [Settings.Shortcut(chord: KeyChord([], .escape), actions: [.enterMode(mainModeId)])]),
        ]
        store = SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in })
        undoManager.groupsByEvent = false
        store.undoManager = undoManager
        model = KeyboardModel(store: store, pauseHotkeys: { [recorder] in recorder.pauses.append($0) })
    }

    private func shortcuts(_ mode: String = mainModeId) -> IdentifiedList<Settings.Shortcut> {
        store.settings.modes.first { $0.name == mode }?.shortcuts ?? []
    }

    /// One step of undo per block, as one event of the window makes it
    private func event(_ action: () -> Void) {
        undoManager.beginUndoGrouping()
        action()
        undoManager.endUndoGrouping()
    }

    /// What is held on the real keyboard comes before what was chosen with the mouse, which is there again after it
    @Test func testHeldKeysComeBeforeTheChosenOnes() {
        assertEquals(model.modifiers, Self.controlOption) // The most shortcuts
        model.choose([.command])
        assertEquals(model.modifiers, [.command])
        model.held = [.shift]
        assertEquals(model.modifiers, [.shift])
        model.held = []
        assertEquals(model.modifiers, [.command])
    }

    /// A capital letter typed into a field beside the keyboard would close the field: its shortcut has no shift
    @Test func testHeldKeysDontChangeWhatIsOpen() {
        model.press(.a)
        model.held = [.shift]
        assertEquals(model.modifiers, Self.controlOption)
        assertEquals(model.open, .chord(a))
        model.record(.look) // Now they are the answer
        assertEquals(model.modifiers, [.shift])
    }

    @Test func testAKeyOpensAndClosesWhatItDoes() {
        model.press(.a)
        assertEquals(model.open, .chord(a))
        model.press(.one)
        assertEquals(model.open, .chord(KeyChord(Self.controlOption, .one)))
        model.press(.rightShift)
        assertEquals(model.open, .chord(KeyChord([.control, .option, .shift], .one)))
        model.press(.one)
        assertEquals(model.open, nil)
        assertEquals(model.modifiers, [.control, .option, .shift])
    }

    /// The keyboard was dark after Space alone was looked up, as if all shortcuts were gone
    @Test func testTheKeyboardIsNotLeftWithKeysThatHaveNoShortcut() {
        for modifiers: KeyChord.Modifiers in [[], [.option, .command]] {
            model.record(.look)
            model.recorded(.chord(KeyChord(modifiers, .space)))
            assertEquals(model.modifiers, modifiers)
            model.close()
            assertEquals(model.modifiers, Self.controlOption)
        }
        event { model.add(.balanceSizes, on: KeyChord([.option, .command], .space)) }
        model.show(.chord(KeyChord([.option, .command], .space)))
        model.close()
        assertEquals(model.modifiers, [.option, .command]) // There it is
    }

    /// Its last keys opened something of macOS: this window doesn't hear that they are let go
    @Test func testWithoutTheKeyboardNothingIsHeldOrRecorded() {
        model.record(.look)
        model.held = [.option, .command]
        model.loseTheKeyboard()
        assertEquals(model.recording, nil)
        assertEquals(model.modifiers, Self.controlOption)
        assertEquals(pauses, [true, false]) // The shortcuts of MarSpace work again
    }

    @Test func testTheKeysOfTheWorkspacesAreLitWhileTheyAreOpen() {
        model.choose([.command])
        model.show(.workspaces)
        assertEquals(model.modifiers, Self.controlOption)
        event { store.update { $0.workspaceShortcuts.goTo = [.option] } }
        assertEquals(model.modifiers, [.option])
        model.choose([.command])
        assertEquals(model.open, nil)
    }

    /// It takes the keys that a workspace has, and the undo gives them back
    @Test func testAnActionForAChordWins() throws {
        let one = KeyChord(Self.controlOption, try #require(KeyLabels.key(typing: "1")))
        assertEquals(store.compiled.shortcuts.winner(one, inMode: mainModeId)?.actions, [.workspace("1")])
        event { model.add(.balanceSizes, on: one) }
        assertEquals(store.compiled.shortcuts.winner(one, inMode: mainModeId)?.actions, [.balanceSizes])
        undoManager.undo()
        assertEquals(store.compiled.shortcuts.winner(one, inMode: mainModeId)?.actions, [.workspace("1")])
    }

    @Test func testAShortcutIsAddedToTheModeThatIsShown() {
        model.show(mode: "resize")
        event { model.add(.balanceSizes, on: a) }
        assertEquals(shortcuts("resize").map(\.actions), [[.enterMode(mainModeId)], [.balanceSizes]])
        assertEquals(shortcuts().map(\.actions), [[.closeWindow]])
    }

    // MARK: Recording

    @Test func testAShortcutGetsTheRecordedKeys() throws {
        let id = try #require(shortcuts().lastId)
        model.press(.a)
        event {
            model.record(.shortcut(id))
            assertEquals(pauses, [true])
            #expect(!model.wasRefused)
            model.recorded(.unknown)
            #expect(model.wasRefused) // And it goes on
            model.recorded(.chord(KeyChord([.command], .f13)))
        }
        assertEquals(pauses, [true, false])
        assertEquals(store.settings.modes[shortcut: id]?.chord, KeyChord([.command], .f13))
        assertEquals(model.open, .chord(KeyChord([.command], .f13)))
        assertEquals(model.modifiers, [.command])
    }

    /// With the modifier keys that are lit, also when they are held
    @Test func testTheNewKeysCanBeClicked() throws {
        let id = try #require(shortcuts().lastId)
        model.press(.a)
        event {
            model.record(.shortcut(id))
            model.press(.shift)
            assertEquals(model.open, .chord(a)) // Still what is edited
            model.press(.b)
        }
        assertEquals(store.settings.modes[shortcut: id]?.chord, KeyChord([.control, .option, .shift], .b))
        assertEquals(pauses, [true, false])
    }

    @Test func testNothingChangesWhenTheRecordingIsCanceled() {
        let before = store.settings
        model.press(.a)
        model.record(.look)
        model.recorded(.cancel)
        assertEquals(model.recording, nil)
        assertEquals(model.open, .chord(a))
        assertEquals(store.settings, before)
        assertEquals(pauses, [true, false])
    }

    /// First what it does, then the keys: pressed or clicked. One step of undo takes it back
    @Test func testANewShortcutGetsTheRecordedKeys() {
        let f13 = KeyChord([.command], .f13)
        event {
            model.record(.new(.balanceSizes))
            assertEquals(pauses, [true])
            assertEquals(shortcuts().count, 1) // Nothing is there until it has keys
            model.recorded(.chord(f13))
        }
        assertEquals(store.compiled.shortcuts.winner(f13, inMode: mainModeId)?.actions, [.balanceSizes])
        assertEquals(model.open, .chord(f13))
        assertEquals(pauses, [true, false])
        undoManager.undo()
        assertEquals(shortcuts().map(\.actions), [[.closeWindow]])
        event {
            model.record(.new(.balanceSizes))
            model.press(.shift)
            model.press(.b)
        }
        assertEquals(store.compiled.shortcuts.winner(KeyChord([.command, .shift], .b), inMode: mainModeId)?.actions, [.balanceSizes])
    }

    /// The keys do the new thing, and the shortcut that had them is still there to get others
    @Test func testANewShortcutTakesTheKeysOfAnotherOne() {
        event {
            model.record(.new(.balanceSizes))
            model.recorded(.chord(a))
        }
        assertEquals(store.compiled.shortcuts.winner(a, inMode: mainModeId)?.actions, [.balanceSizes])
        assertEquals(shortcuts().map(\.actions), [[.closeWindow], [.balanceSizes]])
        #expect(!store.compiled.problems.isEmpty)
    }

    @Test func testACanceledNewShortcutIsNowhere() {
        let before = store.settings
        model.record(.new(.balanceSizes))
        model.recorded(.cancel)
        assertEquals(store.settings, before)
        assertEquals(pauses, [true, false])
    }

    /// MarSpace's own shortcuts would stay off
    @Test func testARecordingEndsWithWhatItIsFor() throws {
        let id = try #require(shortcuts().lastId)
        for leave in [{ self.model.remove(id) }, { self.model.close() }, { self.model.show(mode: "resize") }, { self.model.show(.workspaces) }] {
            recorder.pauses = []
            model.record(.shortcut(id))
            event(leave)
            assertEquals(model.recording, nil)
            assertEquals(pauses, [true, false])
        }
    }

    /// The keys of the whole app went to it: AppKit asks the monitors in any order, and each of them keeps the key
    @Test func testARecordingEndsWithItsModel() throws {
        for _ in 1 ... 20 { // Any of them would be asked before the one below, all but surely
            recorder.pauses = []
            KeyboardModel(store: store, pauseHotkeys: { [recorder] in recorder.pauses.append($0) }).record(.look)
            assertEquals(pauses, [true, false])
        }
        model.record(.look)
        NSApplication.shared.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(Key.a.carbonKeyCode),
        )))
        assertEquals(model.open, .chord(a))
        model.stopRecording()
    }

    // MARK: Modes

    /// Nobody gets stuck in a new one
    @Test func testANewModeIsShownAndHasAWayOut() {
        event { model.addMode(" move ") }
        assertEquals(model.mode, "move")
        assertEquals(store.compiled.shortcuts.winner(KeyChord([], .escape), inMode: "move")?.actions, [.enterMode(mainModeId)])
        undoManager.undo()
        assertEquals(model.mode, mainModeId)
    }

    @Test(arguments: ["", "  ", "resize"])
    func testAModeNeedsANameOfItsOwn(_ name: String) {
        let before = store.settings
        model.addMode(name)
        assertEquals(store.settings, before)
        assertEquals(model.mode, mainModeId)
    }

    @Test func testAModeIsRemovedAndComesBack() {
        model.show(mode: "resize")
        event { model.removeMode() }
        assertEquals(store.settings.modes.map(\.name), [mainModeId])
        assertEquals(model.mode, mainModeId)
        store.undoRemoval()
        assertEquals(store.settings.modes.map(\.name), [mainModeId, "resize"])
    }

    // MARK: Hints

    @Test func testAKeyAloneIsTakenFromTheApps() {
        #expect(KeyChord([], .a).isUsedByApps)
        #expect(KeyChord([.shift], .leftArrow).isUsedByApps)
        #expect(!KeyChord([.control], .a).isUsedByApps)
        #expect(!KeyChord([], .f13).isUsedByApps)
    }

    /// The command line of the action that it replaces is a place to start from. A new one has none
    @Test func testWhereACustomCommandStarts() {
        func custom(_ previous: Action?) -> Action {
            ActionKind.custom.standardAction(previous: previous, mode: mainModeId, workspace: "1", context: .shortcut)
        }
        assertEquals(custom(.balanceSizes), .custom("balance-sizes"))
        assertEquals(custom(nil), .custom(""))
    }
}

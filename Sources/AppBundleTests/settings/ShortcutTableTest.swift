@testable import AppBundle
import Common
import HotKey
import Testing

/// What a key does and where that comes from. The window shows it on the keyboard: nothing that the user made may be missing
@MainActor
@Suite(.serializedGlobally)
struct ShortcutTableTest {
    init() { setUpWorkspacesForTests() }

    private let chord = KeyChord([.control, .option], .one)

    private func compile(_ shortcuts: IdentifiedList<Settings.Shortcut>, workspaces: [String] = ["1"]) -> (config: Config, problems: [SettingsProblem], shortcuts: ShortcutTable) {
        var settings = Settings()
        settings.workspaces.persistent = workspaces
        settings.modes = [Settings.BindingMode(name: mainModeId, shortcuts: shortcuts)]
        return settings.compile(keyForCharacter: { keyNotationToKeyCode[$0.lowercased()] })
    }

    @Test func testTheShortcutsOfAWorkspace() {
        let table = compile([]).shortcuts
        assertEquals(table.claims(chord, inMode: mainModeId).map(\.source), [.workspace("1")])
        assertEquals(table.winner(chord, inMode: mainModeId)?.actions, [.workspace("1")])
        assertEquals(table.winner(KeyChord([.control, .option, .shift], .one), inMode: mainModeId)?.actions, [.moveWindowToWorkspace("1")])
        assertEquals(table.claims(chord, inMode: "another"), [])
    }

    /// The workspace says which keys lead to it. Those that another shortcut took don't anymore
    @Test func testTheKeysThatDoSomething() {
        func goThere(_ table: ShortcutTable) -> [KeyChord] { table.chords(inMode: mainModeId) { $0 == .workspace("1") } }
        let (command, function) = (KeyChord([.command], .one), KeyChord([], .f13))
        assertEquals(goThere(compile([]).shortcuts), [chord])
        assertEquals(goThere(compile([
            Settings.Shortcut(chord: command, actions: [.workspace("1"), .closeWindow]),
            Settings.Shortcut(chord: function, actions: [.workspace("1")]),
            Settings.Shortcut(chord: KeyChord([.command], .two), actions: [.closeWindow, .workspace("1")]), // Closes a window, first of all
        ]).shortcuts), [function, command, chord])
        assertEquals(goThere(compile([Settings.Shortcut(chord: chord, actions: [.balanceSizes])]).shortcuts), [])
    }

    /// Both are there to be seen: the one that lost its keys has no other place where the user finds it
    @Test func testTheLastShortcutOfAChordWinsAndTheOthersStay() {
        let shortcuts: IdentifiedList = [
            Settings.Shortcut(chord: chord, actions: [.focus(.left)]),
            Settings.Shortcut(chord: chord, actions: [.focus(.right)]),
        ]
        let (config, problems, table) = compile(shortcuts)
        assertEquals(table.claims(chord, inMode: mainModeId).map(\.source), [.workspace("1"), .shortcut(shortcuts.ids[0]), .shortcut(shortcuts.ids[1])])
        assertEquals(table.winner(chord, inMode: mainModeId)?.source, .shortcut(shortcuts.ids[1]))
        assertEquals(config.modes[mainModeId]?.bindings["alt-ctrl-1"]?.commands.shellOfCommandsDescription, Action.focus(.right).commandLine)
        assertEquals(problems.map(\.place), [.shortcut(shortcuts.ids[0]), .shortcut(shortcuts.ids[1])])
        assertEquals(problems.map(\.message), ["It's also the shortcut of a workspace", "The shortcut is used twice"])
    }

    /// A shortcut without an action yet, or with an invalid one, takes no keys: the workspace keeps its shortcut
    @Test(arguments: [([], problems: 0), ([.custom("focus nowhere")], problems: 1)] as [(IdentifiedList<Action>, problems: Int)])
    func testAShortcutThatDoesNothingTakesNoKeys(_ actions: IdentifiedList<Action>, problemsOfTheShortcut: Int) {
        let shortcuts: IdentifiedList = [Settings.Shortcut(chord: chord, actions: actions)]
        let (config, problems, table) = compile(shortcuts)
        assertEquals(table.claims(chord, inMode: mainModeId).map(\.source), [.workspace("1"), .shortcut(shortcuts.ids[0])])
        assertEquals(table.winner(chord, inMode: mainModeId)?.source, .workspace("1"))
        assertEquals(config.modes[mainModeId]?.bindings["alt-ctrl-1"]?.commands.shellOfCommandsDescription, "workspace 1")
        assertEquals(problems.map(\.place), Array(repeating: .shortcut(shortcuts.ids[0]), count: problemsOfTheShortcut))
    }
}

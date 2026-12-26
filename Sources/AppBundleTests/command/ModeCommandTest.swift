@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ModeCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc("mode main", ModeCmdArgs(rawArgs: []).with(\.targetMode, .initialized("main")))
        assertEquals(parseCommand("mode").errorOrNil, "ERROR: Argument '<binding-mode>' is mandatory")
    }

    @Test func testParseDoubleDash() {
        testParseSingleCommandSucc(
            "mode -- main",
            ModeCmdArgs(rawArgs: []).with(\.targetMode, .initialized("main")),
        )
        testParseSingleCommandSucc(
            "mode -- --foo",
            ModeCmdArgs(rawArgs: []).with(\.targetMode, .initialized("--foo")),
        )
        assertEquals(parseCommand("mode --").errorOrNil, "ERROR: Argument '<binding-mode>' is mandatory")
    }

    /// A mode that doesn't exist has no bindings: entering it would switch every shortcut off
    @Test func testUnknownModeFails() async {
        config.modes["service"] = Mode(bindings: [:])
        defer { activeMode = mainModeId }
        let result = await parseCommand("mode servce").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["The 'servce' mode doesn't exist. The modes: main, service"])
        assertEquals(activeMode, mainModeId)

        assertEquals(await parseCommand("mode service").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 0)
        assertEquals(activeMode, "service")
    }

    /// "Mode changed" runs when MarSpace is turned off too
    @Test(arguments: ["mode main", "mode service", "echo -- off; mode main"])
    func testOffStaysOffWithAnAutomationOfTheMode(_ automation: String) async {
        defer { resetHotKeys() }
        config.modes = [mainModeId: Mode(bindings: [:]), "service": Mode(bindings: [:])].mapValues { _ in modeWithAShortcut }
        await activateMode_nonCancellable(mainModeId)
        assertEquals(registeredHotkeys.filter(\.isEnabled).count, 1)
        config.onModeChanged = parseCommand(automation).cmdOrDie

        await parseCommand("enable off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(!EngineState.shared.isEnabled)
        assertEquals(activeMode, nil)
        assertEquals(registeredHotkeys.filter(\.isEnabled).count, 0)
        let result = await parseCommand("mode main").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.stderr, ["\(aeroSpaceAppName) is off, and has no active mode then"])

        config.onModeChanged = .empty
        await parseCommand("enable on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(activeMode, mainModeId)
        assertEquals(registeredHotkeys.filter(\.isEnabled).count, 1)
    }

    /// It ended the app
    @Test func testAShortcutThatComesWhileMarSpaceIsOffDoesNothing() async throws {
        defer { resetHotKeys() }
        config.modes = [mainModeId: modeWithAShortcut]
        await activateMode_nonCancellable(mainModeId)
        let hotkey = try #require(registeredHotkeys.singleOrNil())
        func press() async {
            hotkey.keyDownHandler?()
            for _ in 0 ..< 1000 where globalFocus.workspace.name != "there" { await Task.yield() }
        }
        EngineState.shared.isEnabled = false
        await press()
        #expect(globalFocus.workspace.name != "there")
        EngineState.shared.isEnabled = true
        await press()
        assertEquals(globalFocus.workspace.name, "there")
    }

    /// Keys that nobody has
    private var modeWithAShortcut: Mode {
        let binding = HotkeyBinding([.control, .option, .shift, .command], .f19, parseCommand("workspace there").cmdOrDie)
        return Mode(bindings: [binding.descriptionWithKeyCode: binding])
    }
}

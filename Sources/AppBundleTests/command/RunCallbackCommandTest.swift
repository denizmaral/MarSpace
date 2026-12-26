@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct RunCallbackCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testParse() {
        testParseSingleCommandSucc(
            "run-callback on-window-detected",
            RunCallbackCmdArgs(rawArgs: []).with(\.callback, .initialized(.onWindowDetected)),
        )
        testParseSingleCommandSucc(
            "run-callback --for-every-window on-window-detected",
            RunCallbackCmdArgs(rawArgs: [])
                .with(\.callback, .initialized(.onWindowDetected))
                .with(\.forEveryWindow, true),
        )
        testParseSingleCommandSucc(
            "run-callback --window-id 42 on-window-detected",
            RunCallbackCmdArgs(rawArgs: [])
                .with(\.callback, .initialized(.onWindowDetected))
                .with(\.windowId, 42),
        )
        testParseSingleCommandSucc(
            "run-callback on-focus-changed",
            RunCallbackCmdArgs(rawArgs: []).with(\.callback, .initialized(.onFocusChanged)),
        )
        testParseSingleCommandSucc(
            "run-callback on-focused-monitor-changed",
            RunCallbackCmdArgs(rawArgs: []).with(\.callback, .initialized(.onFocusedMonitorChanged)),
        )
    }

    @Test func testParseFailure() {
        testParseCommandFail("run-callback", msg: "ERROR: Argument '(on-window-detected|on-focus-changed|on-focused-monitor-changed)' is mandatory", exitCode: 2)
        testParseCommandFail(
            "run-callback bogus",
            msg: "ERROR: Can't parse 'bogus'.\n       Possible values: (on-window-detected|on-focus-changed|on-focused-monitor-changed)",
            exitCode: 2,
        )
        testParseCommandFail(
            "run-callback --for-every-window --window-id 1 on-window-detected",
            msg: "ERROR: Conflicting arguments: --for-every-window, --window-id",
            exitCode: 2,
        )
        testParseCommandFail(
            "run-callback --for-every-window on-focus-changed",
            msg: "ERROR: --for-every-window requires on-window-detected",
            exitCode: 2,
        )
        testParseCommandFail(
            "run-callback --window-id 1 on-focused-monitor-changed",
            msg: "ERROR: --window-id requires on-window-detected",
            exitCode: 2,
        )
    }

    /// Nothing to do is no failure: a script that asks for the exit code goes on
    @Test(arguments: ["run-callback on-window-detected", "run-callback --for-every-window on-window-detected"])
    func testNoRuleForTheWindow(_ command: String) async {
        config.onWindowDetected = []
        assertEquals(TestWindow.new(id: 1, parent: globalFocus.workspace.rootTilingContainer).focusWindow(), true)
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result, CmdResult(stdout: [], stderr: [], exitCode: Int32ExitCode(rawValue: EXIT_CODE_ZERO)))
    }
}

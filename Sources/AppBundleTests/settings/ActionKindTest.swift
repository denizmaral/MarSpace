@testable import AppBundle
import Common
import Testing

/// What can be chosen for a shortcut or a rule
@MainActor
struct ActionKindTest {
    private func offered(_ context: ActionContext) -> [Action] {
        ActionKind.sections.flatMap(\.kinds).flatMap { kind in
            kind.offeredActions(modes: [mainModeId, "resize"], workspaces: ["1", "T"], context: context)
        }
    }

    /// Reloading is only kept for the shortcuts that have it
    @Test func testEveryKindIsOfferedOnce() {
        assertEquals(ActionKind.sections.flatMap(\.kinds).map(\.rawValue).sorted(), ActionKind.allCases.filter { $0 != .reloadSettings }.map(\.rawValue).sorted())
        assertEquals(ActionKind.notOffered, [.reloadSettings])
        assertEquals(ActionKind.reloadSettings.offeredActions(modes: [mainModeId], workspaces: ["1"], context: .shortcut), [])
    }

    /// Somebody who adds a command decides here whether it's one for a shortcut
    @Test func testEveryCommandIsOfferedOrIsNoneForAShortcut() {
        let elsewhere: Set<CmdKind> = [
            .execAndForget, // It needs what is to run: a custom command
            .enable, // Off, MarSpace has no shortcuts: none could turn it on again
            .reloadConfig, // Settings apply right away
            .split, // The normalization takes it back
            .config, .debugWindows, .echo, .listApps, .listExecEnvVars, .listModes, .listMonitors, .listWindows, .listWorkspaces, .subscribe, // They answer a script
            .mcp, // The client runs it for an agent
            .eval, .runCallback, .test, .testNot, .triggerBinding, ._true, ._false, // Parts of a script
        ]
        var commands: Set<CmdKind> = []
        for action in offered(.shortcut) where ActionKind(action) != .custom {
            for name in action.commandLine.components(separatedBy: " || ") { commands.insert(CmdKind(rawValue: String(name.split(separator: " ")[0]))!) }
        }
        assertEquals(commands.intersection(elsewhere), [])
        assertEquals(commands.union(elsewhere), Set(CmdKind.allCases))
    }

    /// What is offered runs as it is, and has a name of its own. A custom command is written first
    @Test(arguments: [ActionContext.shortcut, .event]) func testWhatIsOfferedWorks(context: ActionContext) {
        let offered = offered(context)
        for action in offered where action != .custom("") {
            if case .failure(let failure) = action.command { Issue.record("\(action.commandLine): \(failure.msg)") }
        }
        assertEquals(Set(offered).count, offered.count)
        assertEquals(Set(offered.map(\.summary)).count, offered.count)
    }

    /// The window was moved without the user
    @Test func testARuleLeavesTheFocusWhereItIs() {
        let follows = offered(.event).filter { $0.commandLine.contains("--focus-follows-window") }
        assertEquals(follows, [])
    }
}

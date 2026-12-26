@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ReadOnlyCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testQueriesAreReadOnly() {
        for command in [
            "list-windows --all", "list-workspaces --focused", "list-apps", "list-monitors", "list-modes",
            "list-exec-env-vars", "config --config-path", "echo -- hi", "test %{app-name} = foo", "true", "false",
        ] {
            #expect(parseCliArgs(command)?.isReadOnly == true, "\(command)")
        }
    }

    /// Read-only commands skip layout. A mutating command must never be read-only
    @Test func testMutatingCommandsAreNotReadOnly() {
        for command in [
            "focus left", "workspace 1", "move left", "layout floating", "pin", "close", "reload-config", "mode main",
            "move-node-to-workspace 2", "fullscreen", "balance-sizes", "enable toggle", "swap left", "tile-floating-windows",
        ] {
            #expect(parseCliArgs(command)?.isReadOnly == false, "\(command)")
        }
    }

    /// As the server does for a status bar that polls
    private func query(_ command: String) async throws {
        let command = try #require(parseCliArgs(command))
        #expect(command.isReadOnly)
        try await runLightSession(.socketServer(command.args), .forceRun, readOnly: command.isReadOnly) { _ = await command.run(.defaultEnv, .emptyStdin) }
    }

    /// h[1, v[2]]: the normalization would flatten it
    private func treeToNormalize() -> Workspace {
        config.enableNormalizationFlattenContainers = true
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply { root in
            TestWindow.new(id: 1, parent: root)
            TilingContainer.newVTiles(parent: root, adaptiveWeight: 1).apply { _ = TestWindow.new(id: 2, parent: $0).focusWindow() }
        }
        return workspace
    }

    private let notNormalized = LayoutDescription.h_tiles([.window(1), .v_tiles([.window(2)])])
    private let normalized = LayoutDescription.h_tiles([.window(1), .window(2)])

    @Test(arguments: ["list-workspaces --focused", "list-windows --all", "list-monitors", "echo -- hi", "test %{workspace} = foo", "true"])
    func testAQueryChangesNothingWhileACommandHasTheQueue(_ command: String) async throws {
        let workspace = treeToNormalize()
        TestWindow.new(id: 3, parent: Workspace.get(byName: "empty").rootTilingContainer).unbindFromParent() // Not collected either
        try await SessionQueue.shared.exclusively(.light, "a command in the middle of its change") {
            let before = Workspace.all.map { fingerprint($0) }
            try await Task.startUnstructured { @MainActor in try await query(command) }.value // Another connection
            assertEquals(Workspace.all.map { fingerprint($0) }, before)
        }
        assertEquals(workspace.rootTilingContainer.layoutDescription, notNormalized)
    }

    @Test func testAQueryRunsNoAutomations() async throws {
        let one = Workspace.get(byName: "one"), two = Workspace.get(byName: "two")
        TestWindow.new(id: 1, parent: one.rootTilingContainer)
        TestWindow.new(id: 2, parent: two.rootTilingContainer)
        #expect(one.focusWorkspace())
        await refreshModel_nonCancellable()
        config.onFocusChanged = parseCommand("workspace one").cmdOrDie
        #expect(two.focusWorkspace()) // A command is about to finish its session
        try await query("list-workspaces --focused")
        #expect(globalFocus.workspace === two)
        await refreshModel_nonCancellable() // The session of the command
        #expect(globalFocus.workspace === one)
    }

    /// A status bar asks for each workspace that it shows, also for one that isn't there
    @Test func testAQueryMakesNoWorkspace() async throws {
        let before = Workspace.all
        try await query("list-windows --workspace nobody-has-been-there")
        #expect(Workspace.all == before)
        let result = await parseCommand("list-windows --count --workspace nobody-has-been-there").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.stdout, ["0"])
    }

    /// `exec-and-forget` gives a script the workspace that was shown. An empty one is gone when the user leaves it, and the script still asks for it
    @Test(arguments: [
        "echo -- hi", "echo -- %{workspace}", "test %{workspace} = nobody", "test-not %{workspace} = nobody", "true", "false",
        "list-windows --all", "list-workspaces --all", "list-workspaces --focused", "list-apps", "list-monitors", "list-modes", "list-exec-env-vars",
    ])
    func testAQueryMakesNoWorkspaceForItsEnvironment(_ command: String) async throws {
        let before = Workspace.all
        let command = try #require(parseCliArgs(command))
        #expect(command.isReadOnly)
        _ = await command.run(CmdEnv().withWorkspaceName("nobody"), .emptyStdin)
        #expect(Workspace.all == before)
    }

    @Test func testAWorkspaceOfTheEnvironmentThatIsGone() async {
        let env = CmdEnv().withWorkspaceName("nobody")
        for command in ["echo -- %{workspace}", "test %{workspace} = nobody", "test-not %{workspace} = nobody"] {
            let result = await parseCommand(command).cmdOrDie.run(env, .emptyStdin)
            assertEquals(result.exitCode.rawValue, 2) // Neither true nor false
            assertEquals(result.stdout, [])
            assertEquals(result.stderr, ["The workspace 'nobody' specified in AEROSPACE_WORKSPACE env variable doesn't exist"])
        }
        let text = await parseCommand("echo -- done").cmdOrDie.run(env, .emptyStdin) // It asks for nothing
        assertEquals(text.exitCode.rawValue, 0)
        assertEquals(text.stdout, ["done"])

        TestWindow.new(id: 1, parent: Workspace.get(byName: "nobody").rootTilingContainer)
        assertEquals(await parseCommand("echo -- %{workspace}").cmdOrDie.run(env, .emptyStdin).stdout, ["nobody"])
        assertEquals(await parseCommand("test %{workspace} = nobody").cmdOrDie.run(env, .emptyStdin).exitCode.rawValue, 0)
    }

    /// Every command of a shell decides for itself: what follows one that changes the model sees it settled, a query settles nothing
    @Test(arguments: [
        ("true && balance-sizes", true), ("balance-sizes && list-windows --all", true), ("true && list-windows --all", false),
        ("false || balance-sizes", true), ("false || echo -- hi", false), ("true || balance-sizes", false),
        ("echo -- hi | balance-sizes", true), ("balance-sizes | echo -- hi", true), ("echo -- hi | true", false),
        ("false; balance-sizes", true), ("balance-sizes; false", true), ("true; false", false),
    ])
    func testOnlyWhatChangesTheModelInAShellIsFollowedByItsRefresh(_ shell: String, isRefreshed: Bool) async {
        let workspace = treeToNormalize()
        await parseCommand(shell).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(workspace.rootTilingContainer.layoutDescription, isRefreshed ? normalized : notNormalized)
    }
}

/// Parses CLI args the same way the server does
@MainActor
private func parseCliArgs(_ command: String) -> (any Command)? {
    let parsed = parseCommand(command.split(separator: " ").map(String.init))
    if let error = parsed.errorOrNil { Issue.record("\(command): \(error)") }
    return parsed.cmdOrNil
}

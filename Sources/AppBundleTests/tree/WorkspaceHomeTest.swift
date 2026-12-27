@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// A workspace belongs to the display where the user put it. It's elsewhere while that one is away, and returns with it
@MainActor
@Suite(.serializedGlobally)
struct WorkspaceHomeTest {
    private static let size = CGSize(width: 1920, height: 1080)
    private var a: Workspace { Workspace.get(byName: "a") }
    private var b: Workspace { Workspace.get(byName: "b") }
    private var c: Workspace { Workspace.get(byName: "c") }
    private var main: Workspace { Workspace.get(byName: "main") }

    /// Display 1 is the main one and shows main, the only one that nobody put anywhere. Display 2 shows a, before that it showed b. Main has the focus
    init() {
        setUpWorkspacesForTests()
        connect(1, 2)
        config.persistentWorkspaces = ["a", "b", "c", "main"]
        for (id, workspace) in [a, b, main].enumerated() {
            TestWindow.new(id: OpaqueWindowId(UInt64(id + 1)), parent: workspace.rootTilingContainer)
        }
        for workspace in [b, a] { #expect(put(workspace, on: 2)) }
        #expect(main.focusWorkspace())
        gcMonitors()
    }

    /// From the left to the right, the first one is the main one
    private func connect(_ displays: CGDirectDisplayID...) {
        setTestMonitors(displays.indices.map { Rect(topLeftX: CGFloat($0) * Self.size.width, topLeftY: 0, width: Self.size.width, height: Self.size.height) }, displays: displays)
        gcMonitors()
    }

    private func info(_ display: CGDirectDisplayID) -> MonitorInfo? { globalSortedMonitorInfos.first { $0.cgDisplayId == display } }
    private func put(_ workspace: Workspace, on display: CGDirectDisplayID) -> Bool {
        info(display)?.takeWorkspace(workspace) == true
    }
    private func display(of name: String) -> CGDirectDisplayID { Workspace.get(byName: name).workspaceMonitorInfo.cgDisplayId }
    private func shown(_ display: CGDirectDisplayID) -> String? { info(display)?.visibleWorkspace.name }
    private func run(_ command: String) async { assertEquals(await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 0) }

    private func settle() async throws {
        await refreshModel_nonCancellable()
        for monitor in globalSortedMonitorInfos { try await monitor.visibleWorkspace.layoutWorkspace() }
    }

    // MARK: The monitor returns

    @Test func testTheWorkspacesReturnWithTheirMonitorAndItShowsTheSameOne() async throws {
        connect(1)
        try await settle()
        assertEquals([display(of: "a"), display(of: "b")], [1, 1])
        assertEquals(shown(1), "main")
        connect(1, 2)
        try await settle()
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [2, 2, 1])
        assertEquals([shown(1), shown(2)], ["main", "a"])
        assertEquals(globalFocus.workspace.name, "main")
    }

    /// The other one is at (0, 0) meanwhile: the positions of both change
    @Test func testTheMainMonitorGoesAndReturns() async throws {
        connect(2)
        try await settle()
        assertEquals(shown(2), "main") // It has the focus
        connect(1, 2)
        try await settle()
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [2, 2, 1])
        assertEquals([shown(1), shown(2)], ["main", "a"])
    }

    /// macOS configures the displays in several steps. In one of them both are there, and the other one is still the main one
    @Test func testTheStepsInBetweenDontMatter() async throws {
        #expect(a.focusWorkspace())
        connect(2)
        try await settle()
        connect(2, 1)
        try await settle()
        #expect(shown(1) != "main")
        connect(1, 2)
        try await settle()
        assertEquals([shown(1), shown(2)], ["main", "a"])
        assertEquals(globalFocus.workspace.name, "a")
    }

    /// In one of the steps, another workspace of the display stands in for the one that it showed. If it has windows, it stays: somebody may look at it
    @Test func testAWorkspaceWithWindowsThatStoodInStays() async throws {
        TestWindow.new(id: 4, parent: c.rootTilingContainer)
        for display in [2, 1] as [CGDirectDisplayID] { #expect(put(c, on: display)) } // Its home is 1 now, not only the main monitor
        #expect(main.focusWorkspace())
        #expect(a.focusWorkspace())
        connect(2)
        try await settle()
        connect(2, 1)
        try await settle()
        assertEquals(shown(1), "c")
        connect(1, 2)
        try await settle()
        assertEquals(display(of: "main"), 1)
        assertEquals([shown(1), shown(2)], ["c", "a"])
    }

    @Test func testAWorkspaceThatIsUsedElsewhereReturnsWithTheFocus() async throws {
        connect(1)
        try await settle()
        #expect(b.focusWorkspace())
        try await settle()
        assertEquals(shown(1), "b")
        connect(1, 2)
        try await settle()
        assertEquals([shown(1), shown(2)], ["main", "b"])
        assertEquals(globalFocus.workspace.name, "b")
        #expect(b.isVisible)
    }

    /// Only a use makes a workspace a recent one. That the monitor of c went away doesn't
    @Test func testAMonitorThatLosesAWorkspaceShowsTheOneThatWasUsedThereLast() async throws {
        connect(1, 2, 3)
        TestWindow.new(id: 4, parent: c.rootTilingContainer)
        #expect(put(c, on: 3))
        #expect(a.focusWorkspace()) // Main is shown, but isn't used anymore from here on
        try await settle()
        connect(1)
        try await settle()
        for workspace in [b, a] {
            #expect(workspace.focusWorkspace())
            try await settle()
        }
        connect(1, 2)
        try await settle()
        assertEquals([shown(1), shown(2)], ["main", "a"])
        assertEquals(display(of: "c"), 1)
    }

    @Test func testTwoEqualDisplaysThatSwapTheirPlacesKeepTheirWorkspaces() async throws {
        #expect(put(main, on: 2)) // Each one was put on its display
        #expect(put(main, on: 1))
        #expect(put(a, on: 2))
        connect(2, 1)
        try await settle()
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [2, 2, 1])
    }

    // MARK: Whose home it is

    @Test(arguments: ["move-workspace-to-monitor --workspace c next", "summon-workspace c"])
    func testAMoveOfTheUserMakesTheMonitorItsHome(command: String) async throws {
        if command.hasPrefix("summon") { #expect(a.focusWorkspace()) }
        TestWindow.new(id: 4, parent: c.rootTilingContainer)
        await run(command)
        assertEquals(display(of: "c"), 2)
        connect(1)
        try await settle()
        assertEquals(display(of: "c"), 1)
        connect(1, 2)
        try await settle()
        assertEquals(display(of: "c"), 2)
    }

    /// "Next" goes around to the only monitor that there is: the workspace doesn't move, and still belongs to the other one
    @Test func testAMoveToTheSameMonitorChangesNothing() async throws {
        connect(1)
        await run("move-workspace-to-monitor --workspace a --wrap-around next")
        connect(1, 2)
        try await settle()
        assertEquals(display(of: "a"), 2)
    }

    /// Nobody put the workspace there: the monitor needed one to show
    @Test func testTheWorkspaceThatAMonitorShowsByItselfReturnsToIt() async throws {
        connect(1, 3)
        let name = try #require(shown(3))
        TestWindow.new(id: 4, parent: Workspace.get(byName: name).rootTilingContainer)
        try await settle()
        assertEquals(display(of: name), 3)
        connect(1)
        try await settle()
        assertEquals(display(of: name), 1)
        connect(1, 3)
        try await settle()
        assertEquals(display(of: name), 3)
        assertEquals(shown(3), name)
    }

    /// The last workspace of the second monitor goes: the one that takes its place stays there. On the main one, it follows the main monitor
    @Test func testTheWorkspaceThatTakesThePlaceOfOneThatWasMovedStays() async throws {
        for workspace in [b, a] { #expect(put(workspace, on: 1)) }
        let name = try #require(shown(2))
        try await settle()
        assertEquals(shown(2), name)
        assertEquals(Workspace.get(byName: name).home, DisplayId(uuidOf: 2))
        assertEquals(main.home, nil)
    }

    /// Every workspace of the main monitor is gone, also the one that it showed before. It takes an empty one from the other monitor, which
    /// isn't at home there anymore
    @Test func testTheWorkspaceThatTheMainMonitorTakesFollowsTheMainMonitor() {
        config.persistentWorkspaces = []
        Workspace.garbageCollectUnusedWorkspaces()
        #expect(put(a, on: 1)) // Before that, it showed main
        for workspace in [Workspace.get(byName: "1"), main, a] { #expect(put(workspace, on: 2)) }
        assertEquals(shown(1), "1")
        assertEquals(Workspace.get(byName: "1").home, nil)
    }

    @Test func testWhatNobodyPutAnywhereFollowsTheMainMonitor() async throws {
        connect(3, 1, 2)
        try await settle()
        assertEquals([display(of: "main"), display(of: "c"), display(of: "a")], [3, 3, 2])
    }

    @Test func testAWorkspaceThatIsPutElsewhereMeanwhileStaysThere() async throws {
        connect(1, 3)
        #expect(put(a, on: 3))
        connect(1, 2, 3)
        try await settle()
        assertEquals([display(of: "a"), display(of: "b")], [3, 2])
    }

    // MARK: The settings

    @Test func testAnAssignmentWinsAndDoesntChangeTheHome() async throws {
        connect(1, 2, 3)
        #expect(put(a, on: 3))
        config.workspaceToMonitorForceAssignment = ["a": [.sequenceNumber(2)]]
        try await settle()
        assertEquals(display(of: "a"), 2)
        config.workspaceToMonitorForceAssignment = ["a": [.pattern(try #require(CaseInsensitiveRegex.new("Monitor 2$").getOrNil { _ in }))]]
        connect(1, 3)
        try await settle()
        assertEquals(display(of: "a"), 3)
        connect(1, 2, 3)
        try await settle()
        assertEquals(display(of: "a"), 2)
        config.workspaceToMonitorForceAssignment = [:]
        try await settle()
        assertEquals(display(of: "a"), 3)
    }

    @Test func testAMonitorThatJoinsShowsItsEmptyAssignedWorkspace() async throws {
        config.workspaceToMonitorForceAssignment = ["assigned": [.sequenceNumber(3)]]
        try await settle()
        assertEquals(display(of: "assigned"), 1)
        connect(1, 2, 3)
        try await settle()
        assertEquals(shown(3), "assigned")
    }

    // MARK: Sessions

    enum SessionKind: CaseIterable { case light, complete }

    /// The main monitor goes, the focus is on the other one, which is at another position now: nothing changed for the focus
    @Test(arguments: SessionKind.allCases)
    func testTheOtherMonitorGoesIsNoChangeOfTheFocus(_ session: SessionKind) async throws {
        #expect(main.focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        #expect(a.focusWorkspace())
        await checkOnFocusChangedCallbacks_nonCancellable()
        config.onFocusedMonitorChanged = parseCommand("workspace monitor-changed").cmdOrDie
        setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: Self.size.width, height: Self.size.height)], displays: [2])
        switch session {
            case .light: try await runLightSession(.hotkeyBinding, .forceRun) {}
            case .complete: try await heavySteps(.layout, missed: MissedChanges.notCollected) { _ in }
        }
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals(prevFocus?.workspace.name, "main")
        assertEquals([display(of: "a"), display(of: "main")], [2, 2]) // At the end of this session, not of the next one
    }

    /// The Space of the fullscreen window went with the monitor
    @Test func testAMonitorThatReturnsShowsTheDesktop() throws {
        let second = try #require(info(2))
        second.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().spaceWhenTheFocusLeft = .macosFullscreen(of: a)
        connect(1)
        connect(1, 2)
        assertEquals(info(2)?.space, .desktop)
    }

    /// As at the start of the process: the first workspace asks where it belongs, and there are no monitors yet
    @Test func testTheVeryFirstWorkspaceIsMadeWithTheMonitors() async throws {
        MonitorNodes.forgetAll()
        let new = Workspace.get(byName: "new")
        #expect(Workspace.all.filter { $0.name == "new" } == [new])
        assertEquals(Monitor.all.count, 2)
        #expect(new.nodeMonitor === MonitorNodes.arrangement.main)
        assertEquals(new.nodeMonitor?.getWorkspacesContainerOrCreate().visibleWorkspaceNameOrStale, nil)
        assertEquals([display(of: "a"), display(of: "main")], [2, 1])
        try await settle() // The focus knows the new nodes, for the next test
    }

    /// The screens change, and before the next session, a preview tries something out: what it takes back is on monitors that there are
    @Test func testAPreviewRightAfterTheScreensChanged() {
        let left = Rect(topLeftX: -Self.size.width, topLeftY: 0, width: Self.size.width, height: Self.size.height)
        setTestMonitors([Rect(topLeftX: 0, topLeftY: 0, width: Self.size.width, height: Self.size.height), left], displays: [1, 3])
        let homes = Workspace.all.map(\.home)
        tryOut(Workspace.all) {
            for monitor in globalSortedMonitorInfos { _ = monitor.visibleWorkspace }
        }
        #expect(Workspace.all.allSatisfy { workspace in Monitor.all.contains { $0 === workspace.nodeMonitor } })
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [1, 1, 1])
        assertEquals(Workspace.all.map(\.home), homes)
        assertEquals(shown(1), "main")
    }

    /// Another display may have its id the next time: it doesn't get the workspaces
    @Test func testADisplayWithoutAnIdentityIsForgottenWhenItGoes() async throws {
        let unknown = kCGNullDirectDisplay
        connect(1, 2, unknown)
        #expect(put(a, on: unknown))
        try await settle()
        assertEquals(display(of: "a"), unknown)
        connect(1, 2)
        assertEquals(display(of: "a"), 1)
        connect(1, 2, unknown)
        try await settle()
        assertEquals(display(of: "a"), 1)
    }

    /// macOS has no other name for them than that there is no name: each one keeps its workspaces, also when another monitor comes
    @Test func testTwoDisplaysWithoutAnIdentity() async throws {
        let unknown = kCGNullDirectDisplay
        connect(1, unknown, unknown)
        let screens = globalSortedMonitorInfos
        #expect(screens[1].takeWorkspace(a))
        #expect(screens[2].takeWorkspace(b))
        connect(1, unknown, unknown, 2)
        try await settle()
        assertEquals([a, b].map(\.workspaceMonitorInfo.position), [screens[1], screens[2]].map(\.position))
        assertEquals(shown(2).map { ["a", "b"].contains($0) }, false)
    }

    // MARK: The lock screen

    /// The user works with a, whose monitor is away, locks the screen, and plugs the monitor in
    @Test func testTheMonitorReturnsWhileTheScreenIsLocked() async throws {
        config.persistentWorkspaces = []
        connect(1)
        #expect(a.focusWorkspace())
        try await settle()
        try await lock { connect(1, 2) }
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [2, 2, 1])
        assertEquals([shown(1), shown(2)], ["main", "a"])
        assertEquals(globalFocus.workspace.name, "a")
        assertEquals([1, 2, 3].map { Window.get(byId: $0)?.nodeWorkspace?.name }, ["a", "b", "main"])
    }

    /// The displays sleep, and wake up at other positions
    @Test func testTheMonitorGoesAndReturnsWhileTheScreenIsLocked() async throws {
        config.persistentWorkspaces = []
        try await lock {
            connect(2)
            try await settle()
            connect(2, 1)
        }
        assertEquals([display(of: "a"), display(of: "b")], [2, 2])
        assertEquals(shown(2), "main") // Nobody put it anywhere, it has the focus, and this is the main monitor now
        assertEquals([1, 2, 3].map { Window.get(byId: $0)?.nodeWorkspace?.name }, ["a", "b", "main"])
    }

    /// A display without an identity goes while the screen is locked. macOS gives its id to the next one, which gets nothing of it
    @Test(arguments: [false, true])
    func testADisplayWithoutAnIdentityGoesWhileTheScreenIsLocked(isReplaced: Bool) async throws {
        config.persistentWorkspaces = []
        let unknown = kCGNullDirectDisplay
        connect(1, unknown)
        #expect(put(a, on: unknown))
        #expect(main.focusWorkspace())
        try await settle()
        try await lock {
            connect(1)
            try await settle()
            if isReplaced { connect(1, unknown) }
        }
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [1, 1, 1])
        connect(1, unknown) // Also not later
        try await settle()
        assertEquals([display(of: "a"), display(of: "b"), display(of: "main")], [1, 1, 1])
    }

    /// While the screen is locked, MarSpace sees no window. Afterwards they are new windows for it, on the workspace that has the focus
    private func lock(_ meanwhile: () async throws -> Void) async throws {
        cacheClosedWindowIfNeeded()
        for id in [1, 2, 3] as [OpaqueWindowId] { Window.get(byId: id)?.unbindFromParent() }
        try await settle()
        try await meanwhile()
        try await settle()
        var windows: [TestWindow] = []
        for id in [1, 2, 3] as [OpaqueWindowId] { windows.append(TestWindow.new(id: id, parent: globalFocus.workspace.rootTilingContainer)) }
        #expect(try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: try #require(windows.first)))
        try await settle()
    }
}

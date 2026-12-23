@testable import AppBundle
import AppKit
import Common
import Testing

/// A workspace goes to another monitor (`move-workspace-to-monitor`, `summon-workspace`). What the monitor that it leaves shows
@MainActor
@Suite(.serializedGlobally)
struct WorkspaceOnAnotherMonitorTest {
    private let first: MonitorInfo
    private let second: MonitorInfo

    /// The first monitor shows a, before that it showed c. The second one shows b, which has the focus
    init() throws {
        setUpWorkspacesForTests()
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1080)])
        gcMonitors()
        first = try #require(globalSortedMonitorInfos.getOrNil(atIndex: 0))
        second = try #require(globalSortedMonitorInfos.getOrNil(atIndex: 1))
        for (index, name) in ["hidden", "c", "a", "b"].enumerated() {
            let workspace = Workspace.get(byName: name)
            TestWindow.new(id: OpaqueWindowId(UInt64(index + 1)), parent: workspace.rootTilingContainer)
            #expect((name == "b" ? second : first).setVisibleWorkspace(workspace))
        }
        #expect(Workspace.get(byName: "b").focusWorkspace())
    }

    private var shown: [String] { [first, second].map(\.visibleWorkspace.name) }

    @Test(arguments: ["move-workspace-to-monitor --workspace hidden next", "summon-workspace hidden"])
    func testAHiddenWorkspaceLeavesWhatItsMonitorShows(command: String) async {
        assertEquals(shown, ["a", "b"])
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(shown, ["a", "hidden"])
    }

    /// The other one that the monitor showed last comes back
    @Test(arguments: ["move-workspace-to-monitor --workspace a next", "summon-workspace a"])
    func testAnotherOneTakesThePlaceOfAShownWorkspace(command: String) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 0)
        assertEquals(shown, ["c", "a"])
    }
}

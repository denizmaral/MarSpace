@testable import AppBundle
import Common
import Testing

/// What a heavy session publishes for the menu bar item and the panel
@MainActor
@Suite(.serializedGlobally)
struct HeavyStepsTest {
    private let workspace: Workspace
    private let window: TestWindow

    init() {
        setUpWorkspacesForTests()
        workspace = Workspace.get(byName: "a")
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        #expect(workspace.focusWorkspace())
    }

    private var published: [OpaqueWindowId]? {
        Desk.shared.picture.workspaces.first { $0.name == workspace.name }?.windows.map(\.id)
    }

    @Test func testAWindowThatWasJustMinimizedIsNotPublished() async throws {
        Desk.shared.takePicture()
        assertEquals(published, [1, 2])
        window.isMacosMinimizedForTest = true
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        #expect(window.parent === macosMinimizedWindowsContainer)
        assertEquals(published, [1])
    }

    @Test func testAWindowIsPublishedInTheSessionInWhichItComesBack() async throws {
        window.isMacosMinimizedForTest = true
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        window.isMacosMinimizedForTest = false
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(published, [1, 2])
    }

    /// A session that only lays out asks no app
    @Test func testALayoutSessionPublishesWithoutAsking() async throws {
        window.onNativeStateReadForTest = { Issue.record("The window was asked for its native state") }
        TestWindow.new(id: 3, parent: workspace.rootTilingContainer)
        try await heavySteps(.layout, missed: MissedChanges.notCollected) { _ in Issue.record("The apps were asked for their windows") }
        assertEquals(published, [1, 2, 3])
    }
}

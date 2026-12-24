@testable import AppBundle
import AppKit
import Common
import Testing

/// What the map shows while a window is held over a workspace is what comes out when it's dropped there
@MainActor
@Suite(.serializedGlobally)
struct DeskPreviewTest {
    private let a: Workspace
    private let b: Workspace
    // periphery:ignore - held: Desk has it weakly
    private let watch: DeskWatch

    init() {
        setUpWorkspacesForTests()
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        config.persistentWorkspaces = ["b"] // Also there while it's empty
        (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        #expect(a.focusWorkspace())
        watch = Desk.shared.watch(.all, pixels: CGSize(width: 1920, height: 1080))
    }

    enum Target: CaseIterable { case empty, tiling, nested, dwindle, scrolling, floating }

    private func buildTarget(_ target: Target) async {
        let root = b.rootTilingContainer
        switch target {
            case .empty: break
            case .tiling:
                for id: UInt64 in 11 ... 13 { TestWindow.new(id: OpaqueWindowId(id), parent: root) }
            case .nested, .dwindle:
                if target == .dwindle { config.newWindowPlacement = .dwindle }
                TestWindow.new(id: 11, parent: root, adaptiveWeight: 3)
                let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
                TestWindow.new(id: 12, parent: column)
                TestWindow.new(id: 13, parent: column).markAsMostRecentChild()
            case .scrolling, .floating:
                for id: UInt64 in 11 ... 13 { TestWindow.new(id: OpaqueWindowId(id), parent: root) }
                await parseCommand("workspace-layout --workspace b \(target == .scrolling ? "scrolling" : "floating")").cmdOrDie.run(.defaultEnv, .emptyStdin)
        }
    }

    /// What a session does after a command
    private func settle() async {
        await refreshModel_nonCancellable()
        Desk.shared.takePicture()
    }

    // periphery:ignore - compared by ==
    private struct State: Equatable {
        var trees: [LayoutDescription] = []
        var windows: [String] = []
        var cascade: [Int] = []

        @MainActor init(_ workspaces: [Workspace]) {
            trees = workspaces.flatMap { [$0.layoutDescription, $0.rootTilingContainer.layoutDescription] }
            cascade = workspaces.map(\.layoutMemory.cascadeStep)
            windows = workspaces.flatMap(\.allLeafWindowsRecursive).map {
                "\($0.windowId) \($0.isFloatedByWorkspaceLayout) \($0.tiledOnFloatingWorkspace?.name ?? "-") \(String(describing: $0.floatingFrameToApply)) " +
                    "\(String(describing: $0.floatingFrameOfWorkspaceLayout)) \($0.isFullscreen) \($0.lifeStatus) \(String(describing: $0.lastAppliedLayoutPhysicalRect))"
            }
        }
    }

    @Test(arguments: Target.allCases)
    func testThePictureOfTheDropIsThePictureAfterIt(target: Target) async throws {
        let root = a.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: root)
        TestWindow.new(id: 2, parent: root)
        #expect(window.focusWindow())
        await buildTarget(target)
        await settle()
        let (before, picture) = (State([a, b]), Desk.shared.picture)
        Desk.shared.hold(1, over: "b")
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        #expect(promised != picture)
        assertEquals(State([a, b]), before) // It was only tried
        assertEquals(Desk.shared.picture, picture)

        let result = await DeskAction.moveWindow(1, toWorkspace: "b").command?.run(.defaultEnv, .emptyStdin)
        assertEquals(result?.exitCode.rawValue, 0)
        await settle()
        assertEquals(Desk.shared.picture, promised)
        assertEquals(Desk.shared.pictureOfTheDrop, nil) // It's there
        #expect(Desk.shared.picture.workspaces.first { $0.name == "b" }?.places?[1] != nil)
        Desk.shared.letGo()
    }

    /// A window that the user tiled on a floating workspace is a tile there and floats elsewhere: the way out and the way back
    @Test func testAWindowThatIsATileOnAFloatingWorkspace() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await buildTarget(.floating)
        let tiled = try #require(b.floatingWindows.first)
        #expect(tiled.focusWindow())
        await parseCommand("layout tiling").cmdOrDie.run(.defaultEnv, .emptyStdin)
        await settle()
        assertEquals(tiled.tiledOnFloatingWorkspace, b)
        let other = try #require(b.floatingWindows.first { $0.isFloatedByWorkspaceLayout })
        let before = State([a, b])
        for window in [tiled, other] {
            Desk.shared.hold(window.windowId, over: "a")
            assertEquals(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "a" }?.windows.map(\.id), [1, window.windowId])
            assertEquals(State([a, b]), before)
        }
        Desk.shared.letGo()
    }

    @Test func testItsDialogsGoAlong() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let dialog = TestWindow.new(id: 2, parent: a.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        TestWindow.new(id: 3, parent: a.rootTilingContainer)
        await settle()
        Desk.shared.hold(1, over: "b")
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        assertEquals(Set(promised.workspaces.first { $0.name == "b" }?.windows.map(\.id) ?? []), [1, 2])
        assertEquals(promised.workspaces.first { $0.name == "a" }?.windows.map(\.id), [3])
        assertEquals(dialog.nodeWorkspace, a)
        Desk.shared.letGo()
    }

    /// It's on every workspace that is shown: the session takes it back from one that isn't
    @Test func testAPinnedWindowStaysOnTheWorkspaceThatIsShown() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let pinned = TestWindow.new(id: 2, parent: a.floatingWindowsContainer)
        pinned.isPinned = true
        TestWindow.new(id: 3, parent: b.rootTilingContainer)
        await settle()
        let before = State([a, b])
        Desk.shared.hold(2, over: "b")
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        assertEquals(State([a, b]), before)
        assertEquals(promised.workspaces.first { $0.name == "a" }?.windows.map(\.id), [1, 2])
        assertEquals(promised.workspaces.first { $0.name == "b" }?.windows.map(\.id), [3])
        _ = await DeskAction.moveWindow(2, toWorkspace: "b").command?.run(.defaultEnv, .emptyStdin)
        await settle()
        assertEquals(Desk.shared.picture, promised)
        Desk.shared.letGo()
    }

    /// The desk goes on while the window is held
    @Test func testItFollowsTheDesk() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await settle()
        Desk.shared.hold(1, over: "b")
        assertEquals(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "b" }?.windows.map(\.id), [1])
        TestWindow.new(id: 2, parent: b.rootTilingContainer) // Opened meanwhile
        await settle()
        assertEquals(Set(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "b" }?.windows.map(\.id) ?? []), [1, 2])
        Window.get(byId: 1)?.unbindFromParent() // Closed
        await settle()
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.letGo()
        Desk.shared.hold(2, over: "b") // Where it came from
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.hold(2, over: "gone")
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.letGo()
    }
}

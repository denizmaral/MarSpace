@testable import AppBundle
import AppKit
import Common
import Testing

/// What the map shows while a window is held over a workspace, or a workspace over a monitor, is what comes out when it's dropped there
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
        var all: [String] = []
        var homes: [DisplayId?] = []
        var shown: [String] = []
        var focus = ""

        @MainActor init(_ workspaces: [Workspace]) {
            trees = workspaces.flatMap { [$0.layoutDescription, $0.rootTilingContainer.layoutDescription] }
            cascade = workspaces.map(\.layoutMemory.cascadeStep)
            all = Workspace.all.map(\.name)
            homes = Workspace.all.map(\.home)
            shown = Monitor.all.sorted { $0.info.position.topLeftCorner.x < $1.info.position.topLeftCorner.x }.flatMap(\.children)
                .compactMap { $0 as? WorkspacesContainer }.map { "\($0.visibleWorkspaceNameOrStale ?? "-") \($0.prevVisibleWorkspaceName ?? "-") \($0.workspaceThatIsElsewhere ?? "-")" }
            focus = "\(globalFocus.workspace.name) \(String(describing: globalFocus.windowOrNil?.windowId))"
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
        Desk.shared.hold(for: .moveWindow(1, toWorkspace: "b"))
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        #expect(promised != picture)
        assertEquals(State([a, b]), before) // It was only tried
        assertEquals(Desk.shared.picture, picture)

        assertEquals(await DeskAction.moveWindow(1, toWorkspace: "b").perform(), .done)
        await settle()
        assertEquals(Desk.shared.picture, promised)
        assertEquals(Desk.shared.pictureOfTheDrop, nil) // It's there
        #expect(Desk.shared.picture.workspaces.first { $0.name == "b" }?.places?[1] != nil)
        Desk.shared.letGo()
    }

    /// What a drop at a place among the tiles does
    enum Kind {
        case swap, beside, edge

        init?(_ action: DeskAction) {
            switch action {
                case .placeWindow(_, .swap): self = .swap
                case .placeWindow(_, .beside): self = .beside
                case .placeWindow(_, .edge): self = .edge
                default: return nil
            }
        }
    }

    /// All over a workspace, in parts of its screen
    private static let places = stride(from: 0.02, through: 0.98, by: 0.08).flatMap { x in
        stride(from: 0.03, through: 0.97, by: 0.1).map { CGPoint(x: x, y: $0) }
    }

    /// What it shows is what comes out, and until then nothing happens
    /// - Returns: nil: it's over its own place, and goes back
    private func drop(_ window: OpaqueWindowId, onTheTilesOfBAt place: CGPoint) async throws -> Kind? {
        let (before, picture) = (State([a, b]), Desk.shared.picture)
        let action = Desk.shared.action(dropping: window, on: "b", at: place)
        assertEquals(State([a, b]), before)
        guard let action else { return nil }
        Desk.shared.hold(for: action)
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        assertEquals(State([a, b]), before) // It was only tried
        assertEquals(Desk.shared.picture, picture)
        Desk.shared.letGo()
        assertEquals(await action.perform(), .done)
        await settle()
        assertEquals(Desk.shared.picture, promised, additionalMsg: "\(action) at \(place)")
        let kind = Kind(action)
        #expect(kind != nil, "\(action) is at no place")
        return kind
    }

    /// Each time from where the last drop put the windows. A workspace that isn't shown was never laid out
    @Test(arguments: [
        (.tiling, [.swap, .beside, .edge]), (.nested, [.swap, .beside, .edge]), (.dwindle, [.swap, .beside, .edge]),
        (.scrolling, [.swap, .beside]), // The strip goes on beyond the edges
    ] as [(Target, Set<Kind>)], [true, false])
    func testThePictureOfADropOnItsOwnWorkspace(_ target: (layout: Target, kinds: Set<Kind>), isShown: Bool) async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await buildTarget(target.layout)
        if isShown { #expect(b.focusWorkspace()) }
        await settle()
        let focused = b.mostRecentWindowRecursive
        var kinds: Set<Kind> = []
        for place in Self.places {
            if let kind = try await drop(12, onTheTilesOfBAt: place) { kinds.insert(kind) }
            assertEquals(b.mostRecentWindowRecursive, focused)
            assertEquals(Set(b.allLeafWindowsRecursive.map(\.windowId)), [11, 12, 13])
        }
        assertEquals(kinds, target.kinds)
    }

    /// Each time from there. It trades places with none, and nowhere it goes back. The workspace has it as its last used window then, like after the
    /// command that moves a window
    @Test(arguments: [
        (.tiling, [.beside, .edge]), (.nested, [.beside, .edge]), (.dwindle, [.beside, .edge]), (.scrolling, [.beside]),
    ] as [(Target, Set<Kind>)], [true, false])
    func testThePictureOfADropFromAnotherWorkspace(_ target: (layout: Target, kinds: Set<Kind>), isShown: Bool) async throws {
        for id: UInt64 in 1 ... 2 { TestWindow.new(id: OpaqueWindowId(id), parent: a.rootTilingContainer) }
        await buildTarget(target.layout)
        if isShown { #expect(b.focusWorkspace()) }
        await settle()
        var kinds: Set<Kind> = []
        for place in Self.places {
            kinds.insert(try #require(try await drop(1, onTheTilesOfBAt: place)))
            assertEquals(b.mostRecentWindowRecursive?.windowId, 1)
            assertEquals(Set(b.allLeafWindowsRecursive.map(\.windowId)), [1, 11, 12, 13])
            assertEquals(await DeskAction.moveWindow(1, toWorkspace: "a").perform(), .done)
            await settle()
        }
        assertEquals(kinds, target.kinds)
    }

    /// It's all that the picture shows of the workspace: the tiles under it can't be meant
    @Test func testAWindowInTheFullscreenOfMarSpaceHidesThePlacesOfTheTiles() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await buildTarget(.nested)
        let full = try #require(Window.get(byId: 12))
        full.markAsMostRecentChild()
        full.isFullscreen = true
        await settle()
        for place in Self.places {
            #expect(Desk.shared.action(dropping: 12, on: "b", at: place) == nil)
            #expect(Desk.shared.action(dropping: 1, on: "b", at: place) == .moveWindow(1, toWorkspace: "b"))
        }
        #expect(full.isFullscreen) // It was only asked
    }

    /// The windows of a floating workspace have no places in a layout, and neither has a floating window
    @Test func testNothingIsRearrangedWithoutALayout() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: a.floatingWindowsContainer)
        await buildTarget(.floating)
        await settle()
        for place in [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.02, y: 0.5)] {
            #expect(Desk.shared.action(dropping: floating.windowId, on: "a", at: place) == nil)
            #expect(Desk.shared.action(dropping: 11, on: "b", at: place) == nil)
            #expect(Desk.shared.action(dropping: floating.windowId, on: "b", at: place) == .moveWindow(2, toWorkspace: "b"))
            #expect(Desk.shared.action(dropping: 1, on: "b", at: place) == .moveWindow(1, toWorkspace: "b"))
        }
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
            Desk.shared.hold(for: .moveWindow(window.windowId, toWorkspace: "a"))
            assertEquals(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "a" }?.windows.map(\.id), [1, window.windowId])
            assertEquals(State([a, b]), before)
        }
        Desk.shared.letGo()
    }

    enum WorkspaceDrop: CaseIterable { case hidden, shown, inPlaceOfTheFocusedOne, onNewMonitor }

    @Test(arguments: WorkspaceDrop.allCases)
    func testThePictureOfAWorkspaceOnAnotherMonitor(_ drop: WorkspaceDrop) async throws {
        setTestMonitorSizes([CGSize(width: 1920, height: 1080), CGSize(width: 2560, height: 1440)])
        gcMonitors()
        config.persistentWorkspaces = ["a", "b", "c"]
        let (first, second) = (globalSortedMonitorInfos[0], globalSortedMonitorInfos[1])
        let c = Workspace.get(byName: "c")
        // A new monitor shows an empty workspace, which goes away when another one is shown there
        if drop != .onNewMonitor { #expect(second.takeWorkspace(c)) }
        _ = second.visibleWorkspace // It's there from now on
        for (id, workspace) in [(1, a), (2, a), (3, b), (4, c)] as [(UInt64, Workspace)] {
            TestWindow.new(id: OpaqueWindowId(id), parent: workspace.rootTilingContainer)
        }
        #expect(a.focusWorkspace())
        await settle()
        let action: DeskAction = switch drop {
            case .hidden, .onNewMonitor: .moveWorkspace("b", toMonitor: second.position)
            case .shown: .moveWorkspace("a", toMonitor: second.position)
            case .inPlaceOfTheFocusedOne: .moveWorkspace("c", toMonitor: first.position)
        }
        let (before, picture) = (State([a, b, c]), Desk.shared.picture)
        Desk.shared.hold(for: action)
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        #expect(promised != picture)
        assertEquals(State([a, b, c]), before) // It was only tried
        assertEquals(await action.perform(), .done)
        Desk.shared.letGo()
        await settle()
        assertEquals(Desk.shared.picture, promised)
        assertEquals(Desk.shared.picture.focusedWorkspace?.isVisible, true)
    }

    @Test func testItsDialogsGoAlong() async throws {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let dialog = TestWindow.new(id: 2, parent: a.floatingWindowsContainer)
        dialog.dialogLink = DialogLink(of: 2, isModal: false, mainWindow: 1, lastFocused: nil)
        TestWindow.new(id: 3, parent: a.rootTilingContainer)
        await settle()
        Desk.shared.hold(for: .moveWindow(1, toWorkspace: "b"))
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
        Desk.shared.hold(for: .moveWindow(2, toWorkspace: "b"))
        let promised = try #require(Desk.shared.pictureOfTheDrop)
        assertEquals(State([a, b]), before)
        assertEquals(promised.workspaces.first { $0.name == "a" }?.windows.map(\.id), [1, 2])
        assertEquals(promised.workspaces.first { $0.name == "b" }?.windows.map(\.id), [3])
        assertEquals(await DeskAction.moveWindow(2, toWorkspace: "b").perform(), .done)
        await settle()
        assertEquals(Desk.shared.picture, promised)
        Desk.shared.letGo()
    }

    /// The desk goes on while the window is held
    @Test func testItFollowsTheDesk() async {
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        await settle()
        Desk.shared.hold(for: .moveWindow(1, toWorkspace: "b"))
        assertEquals(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "b" }?.windows.map(\.id), [1])
        TestWindow.new(id: 2, parent: b.rootTilingContainer) // Opened meanwhile
        await settle()
        assertEquals(Set(Desk.shared.pictureOfTheDrop?.workspaces.first { $0.name == "b" }?.windows.map(\.id) ?? []), [1, 2])
        Window.get(byId: 1)?.unbindFromParent() // Closed
        await settle()
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.letGo()
        Desk.shared.hold(for: .moveWindow(2, toWorkspace: "b")) // Where it came from
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.hold(for: .moveWindow(2, toWorkspace: "gone"))
        #expect(Desk.shared.pictureOfTheDrop == nil)
        Desk.shared.letGo()
    }
}

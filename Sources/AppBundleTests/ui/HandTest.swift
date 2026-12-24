@testable import AppBundle
import AppKit
import Common
import Testing

/// Carrying a window to another workspace on the map
@MainActor
@Suite(.serializedGlobally)
struct HandTest {
    private let a: Workspace
    private let b: Workspace
    /// Runs the command without a session: no app is asked here
    private let hand = Hand(desk: .shared) { action in
        _ = await action.command?.run(.defaultEnv, .emptyStdin)
        Desk.shared.takePicture()
    }
    // periphery:ignore - held: Desk has it weakly
    private let watch: DeskWatch
    private static let area = CGRect(x: 40, y: 66, width: 1200, height: 760)

    init() {
        setUpWorkspacesForTests()
        config.persistentWorkspaces = ["c"]
        (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        #expect(a.focusWorkspace())
        for id: UInt64 in 1 ... 2 { TestWindow.new(id: OpaqueWindowId(id), parent: a.rootTilingContainer) }
        TestWindow.new(id: 3, parent: b.rootTilingContainer)
        Workspace.garbageCollectUnusedWorkspaces()
        Desk.shared.takePicture()
        watch = Desk.shared.watch(.all, pixels: CGSize(width: 1920, height: 1080))
    }

    /// The map as it's drawn now
    private var surface: DeskSurface {
        DeskSurface(picture: Desk.shared.pictureOfTheDrop ?? Desk.shared.picture, plan: MapPlan(hand.held?.desk ?? Desk.shared.picture, in: Self.area))
    }

    private func middle(of window: OpaqueWindowId) throws -> CGPoint {
        let frame = try #require(surface.frame(of: window))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func middle(of workspace: String) throws -> CGPoint {
        let screen = try #require(surface.plan.screens[workspace])
        return CGPoint(x: screen.midX, y: screen.midY)
    }

    private func untilItLanded() async throws {
        for _ in 0 ..< 200 where hand.held != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(hand.held == nil)
        #expect(Desk.shared.pictureOfTheDrop == nil)
    }

    private func windows(_ picture: DeskPicture?, _ workspace: String) -> [OpaqueWindowId]? {
        picture?.workspaces.first { $0.name == workspace }?.windows.map(\.id)
    }

    @Test func testAWindowIsCarriedToAnotherWorkspace() async throws {
        let start = try middle(of: 1)
        hand.drag(from: start, to: CGPoint(x: start.x + 5, y: start.y), on: surface)
        let held = try #require(hand.held)
        assertEquals(held.window.id, 1)
        assertEquals([held.source, held.target], ["a", "a"])
        #expect(Desk.shared.pictureOfTheDrop == nil)

        let end = try middle(of: "b")
        hand.drag(from: start, to: end, on: surface)
        assertEquals(held.target, "b")
        assertEquals(held.pointer, end)
        assertEquals(windows(Desk.shared.pictureOfTheDrop, "a"), [2])
        assertEquals(windows(Desk.shared.pictureOfTheDrop, "b"), [3, 1])
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)])) // Nothing happened yet

        let place = try #require(surface.frame(of: 1))
        hand.drop(on: surface)
        assertEquals(held.size, place.size)
        try await untilItLanded()
        assertEquals(b.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(1)]))
        assertEquals(windows(Desk.shared.picture, "b"), [3, 1])
        assertEquals(globalFocus.workspace, a) // The user stays
    }

    @Test func testBesideTheWorkspacesItGoesBack() async throws {
        let start = try middle(of: 1)
        hand.drag(from: start, to: try middle(of: "b"), on: surface)
        hand.drag(from: start, to: try middle(of: "b"), on: surface)
        assertEquals(hand.held?.target, "b")
        hand.drag(from: start, to: CGPoint(x: -500, y: -500), on: surface)
        assertEquals(hand.held?.target, "a")
        #expect(Desk.shared.pictureOfTheDrop == nil)
        hand.drop(on: surface)
        try await untilItLanded()
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    /// The mouse button is still down after it: the window isn't picked up again until the next press
    @Test func testEscapePutsItBack() async throws {
        let start = try middle(of: 1)
        for _ in 0 ..< 2 { hand.drag(from: start, to: try middle(of: "b"), on: surface) }
        hand.putBack()
        try await untilItLanded()
        hand.drag(from: start, to: try middle(of: "b"), on: surface)
        #expect(hand.held == nil)
        hand.drop(on: surface)
        hand.release()
        assertEquals(windows(Desk.shared.picture, "a"), [1, 2])
        hand.drag(from: start, to: start, on: surface)
        assertEquals(hand.held?.window.id, 1)
        hand.letGo()
    }

    @Test func testTheWindowPutsItBackAndLetsItGo() async throws {
        let model = WindowModel(store: SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }))
        let start = try middle(of: 1)
        model.comeCloser(to: "a") // Escape is about the window first
        model.hand.drag(from: start, to: start, on: surface)
        #expect(model.press(.escape))
        #expect(model.open(Desk.shared.picture) != nil)
        for _ in 0 ..< 200 where model.hand.held != nil { try await Task.sleep(for: .milliseconds(10)) }
        model.hand.release()
        model.hand.drag(from: start, to: start, on: surface)
        assertEquals(model.hand.held?.window.id, 1)
        model.close()
        #expect(model.hand.held == nil)
    }

    @Test func testBetweenTheWindowsThereIsNothingToPickUp() throws {
        hand.drag(from: CGPoint(x: -500, y: -500), to: try middle(of: 1), on: surface)
        hand.drag(from: CGPoint(x: -500, y: -500), to: try middle(of: 1), on: surface)
        #expect(hand.held == nil)
    }

    /// The last window of a workspace: its place on the map stays while it's held, and so does that of the empty one that gets it
    @Test func testTheWorkspacesStayWhereTheyAreWhileItIsHeld() async throws {
        let before = surface.plan
        let start = try middle(of: 3)
        for _ in 0 ..< 2 { hand.drag(from: start, to: try middle(of: "c"), on: surface) }
        assertEquals(hand.held?.target, "c")
        assertEquals(windows(Desk.shared.pictureOfTheDrop, "b"), [])
        assertEquals(surface.plan, before)
        hand.drop(on: surface)
        try await untilItLanded()
        assertEquals(windows(Desk.shared.picture, "c"), [3])
        #expect(surface.plan != before)
    }

    /// The session takes it back to the workspace that is shown, and the tile flies there too
    @Test func testAPinnedWindowFliesToTheWorkspaceThatIsShown() async throws {
        let pinned = TestWindow.new(id: 4, parent: a.floatingWindowsContainer)
        pinned.isPinned = true
        pinned.observeFrame(Rect(topLeftX: 200, topLeftY: 200, width: 400, height: 300))
        Desk.shared.takePicture()
        let start = try middle(of: 4)
        for _ in 0 ..< 2 { hand.drag(from: start, to: try middle(of: "b"), on: surface) }
        let held = try #require(hand.held)
        assertEquals(held.window.id, 4)
        assertEquals(held.target, "b")
        let screen = try #require(surface.plan.screens["a"])
        hand.drop(on: surface)
        #expect(screen.contains(held.pointer))
        try await untilItLanded()
    }

    @Test func testAWindowThatIsClosedWhileItIsHeld() async throws {
        let start = try middle(of: 1)
        for _ in 0 ..< 2 { hand.drag(from: start, to: try middle(of: "b"), on: surface) }
        Window.get(byId: 1)?.unbindFromParent()
        Desk.shared.takePicture()
        hand.drop(on: surface)
        try await untilItLanded()
        assertEquals(b.rootTilingContainer.layoutDescription, .h_tiles([.window(3)]))
    }
}

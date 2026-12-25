@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

/// The map under a real mouse: its events go through the window and its views, down to what they do
@MainActor
@Suite(.serializedGlobally)
struct WorkspaceMapTest {
    private let a: Workspace
    private let b: Workspace
    private static let size = CGSize(width: 1280, height: 860)

    init() {
        setUpWorkspacesForTests()
        _ = NSApplication.shared
        config.persistentWorkspaces = ["c"]
        (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        #expect(a.focusWorkspace())
        for id: UInt64 in 1 ... 2 { TestWindow.new(id: OpaqueWindowId(id), parent: a.rootTilingContainer) }
        TestWindow.new(id: 3, parent: b.rootTilingContainer)
        Workspace.garbageCollectUnusedWorkspaces()
        Desk.shared.takePicture()
    }

    private var surface: DeskSurface {
        DeskSurface(picture: Desk.shared.picture, plan: MapPlan(Desk.shared.picture, on: .window(Self.size, area: WindowGeometry(size: Self.size).map)))
    }

    private func middle(of window: OpaqueWindowId) throws -> CGPoint {
        let frame = try #require(surface.frame(of: window))
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func middle(of workspace: String) throws -> CGPoint {
        let screen = try #require(surface.plan.screens[workspace])
        return CGPoint(x: screen.midX, y: screen.midY)
    }

    private func withTheWindow(_ body: (WindowModel, WindowMouse) async throws -> Void) async throws {
        let suite = "WorkspaceMapTest"
        UserDefaults().removePersistentDomain(forName: suite)
        let controller = WindowController(
            store: SettingsStore(settings: .defaults, repository: nil, applyToEngine: { _ in }), defaults: try #require(UserDefaults(suiteName: suite)),
        )
        let window = controller.makeWindow()
        defer { window.close() }
        window.setContentSize(Self.size)
        try await body(try #require(controller.model), try await WindowMouse(window))
    }

    private func untilNothingIsHeld(_ hand: Hand) async throws {
        for _ in 0 ..< 200 where hand.held != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(hand.held == nil)
    }

    /// Wherever the mouse is on it: over a window that is beside another one, over the only window, over nothing
    @Test(arguments: [("a", 1), ("a", 2), ("b", 3), ("c", nil)] as [(String, OpaqueWindowId?)])
    func testAClickComesCloser(_ workspace: String, _ window: OpaqueWindowId?) async throws {
        try await withTheWindow { model, mouse in
            try await mouse.click(try window.map { try middle(of: $0) } ?? middle(of: workspace))
            assertEquals(model.open(Desk.shared.picture)?.name, workspace)
        }
    }

    /// Escape puts the window back, and the click after it is a click again
    @Test func testTheMousePicksAWindowUpAndEscapePutsItBack() async throws {
        try await withTheWindow { model, mouse in
            let (start, end) = (try middle(of: 1), try middle(of: "b"))
            try await mouse.drag(from: start, to: end)
            let held = try #require(model.hand.held)
            assertEquals(held.window?.id, 1)
            assertEquals([held.source, held.target], ["a", "b"])
            assertEquals(held.pointer, end)
            model.stepBack()
            try await mouse.release(at: end)
            try await untilNothingIsHeld(model.hand)
            assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
            #expect(model.open(Desk.shared.picture) == nil) // The drag was no click
            try await mouse.click(end)
            assertEquals(model.open(Desk.shared.picture)?.name, "b")
        }
    }

    @Test func testTheMouseDropsAWindow() async throws {
        // Without a session: no app is asked here
        let hand = Hand(desk: .shared) { action in
            _ = await action.perform()
            Desk.shared.takePicture()
        }
        let watch = Desk.shared.watch(.all, pixels: Self.size)
        let window = windowWithTheMap(hand)
        defer { window.close() }
        let mouse = try await WindowMouse(window)
        let end = try middle(of: "b")
        try await mouse.drag(from: try middle(of: 1), to: end)
        try await mouse.release(at: end)
        try await untilNothingIsHeld(hand)
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(2)]))
        assertEquals(b.rootTilingContainer.layoutDescription, .h_tiles([.window(3), .window(1)]))
        withExtendedLifetime(watch) {}
    }

    /// By its name, to a monitor that was just plugged in: no workspace of it is on the map yet
    @Test func testTheMouseCarriesAWorkspaceToAnotherMonitor() async throws {
        let screen = CGSize(width: 1920, height: 1080)
        setTestMonitorSizes([screen, screen])
        gcMonitors()
        let position = globalSortedMonitorInfos[1].position
        Desk.shared.takePicture()
        let hand = Hand(desk: .shared) { action in
            _ = await action.perform()
            Desk.shared.takePicture()
        }
        let window = windowWithTheMap(hand)
        defer { window.close() }
        let mouse = try await WindowMouse(window)
        let (start, heights) = (try #require(surface.plan.screens["b"]), try #require(surface.plan.heights[position]))
        let end = CGPoint(x: start.minX + 10, y: (heights.lowerBound + heights.upperBound) / 2)
        try await mouse.drag(from: CGPoint(x: start.minX + 10, y: start.maxY + surface.plan.label / 2), to: end)
        assertEquals(hand.held?.workspace?.name, "b")
        try await mouse.release(at: end)
        try await untilNothingIsHeld(hand)
        assertEquals(globalSortedMonitorInfos[1].visibleWorkspace, b)
    }

    /// From close by, the windows of a workspace are as large as they get: the mouse means them where the camera shows them
    @Test func testTheMouseRearrangesTheWorkspaceThatIsOpen() async throws {
        let hand = Hand(desk: .shared) { action in
            _ = await action.perform()
            Desk.shared.takePicture()
        }
        let watch = Desk.shared.watch(.all, pixels: Self.size)
        let place = CGRect(x: 60, y: 120, width: 800, height: 450)
        let window = windowWithTheMap(hand, closeUp: .init(workspace: "a", place: place))
        defer { window.close() }
        let mouse = try await WindowMouse(window)
        let (left, right) = (CGPoint(x: place.minX + 200, y: place.midY), CGPoint(x: place.minX + 600, y: place.midY))
        try await mouse.drag(from: left, to: right)
        assertEquals(hand.held?.window?.id, 1)
        assertEquals(hand.held?.pointer, right)
        try await mouse.release(at: right)
        try await untilNothingIsHeld(hand)
        assertEquals(a.rootTilingContainer.layoutDescription, .h_tiles([.window(2), .window(1)]))
        withExtendedLifetime(watch) {}
    }

    private func windowWithTheMap(_ hand: Hand, closeUp: WorkspaceMap.CloseUp? = nil) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MapOfTheDesk(hand: hand, size: Self.size, closeUp: closeUp))
        return window
    }

    private struct MapOfTheDesk: View {
        let hand: Hand
        let size: CGSize
        let closeUp: WorkspaceMap.CloseUp?

        var body: some View {
            WorkspaceMap(
                picture: Desk.shared.picture, hand: hand, movesWindows: true,
                stage: .window(size, area: WindowGeometry(size: size).map), closeUp: closeUp, border: AppBundle.Settings.Appearance.FocusBorder(), ringed: "a",
            ) { _ in }
                .allowsWindowActivationEvents() // Like the window
        }
    }
}

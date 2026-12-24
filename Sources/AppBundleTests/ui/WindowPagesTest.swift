@testable import AppBundle
import AppKit
import Common
import HotKey
import SwiftUI
import Testing

/// The pages of the window under a real mouse, see ``WindowMouse``
@MainActor
@Suite(.serializedGlobally)
struct WindowPagesTest {
    private let defaults: UserDefaults

    init() throws {
        setUpWorkspacesForTests()
        _ = NSApplication.shared
        let suite = "WindowPagesTest"
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = try #require(UserDefaults(suiteName: suite))
        Desk.shared.takePicture()
    }

    private func withTheWindow(
        _ settings: AppBundle.Settings = .defaults, at place: WindowPlace, size: CGSize = CGSize(width: 1280, height: 860),
        _ body: (WindowModel, WindowMouse) async throws -> Void,
    ) async throws {
        let controller = WindowController(store: SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }), defaults: defaults)
        let window = controller.makeWindow()
        defer { window.close() }
        window.setContentSize(size)
        let model = try #require(controller.model)
        model.go(to: place)
        let mouse = try await WindowMouse(window)
        try await Task.sleep(for: .milliseconds(400)) // The page has come in
        try await body(model, mouse)
    }

    /// Carried over the next one it's behind it, and the drag is no click
    @Test func testTheMouseCarriesARuleToAnotherPlace() async throws {
        var settings = AppBundle.Settings()
        let apps = ["test.first", "test.second", "test.third"]
        settings.windowRules = IdentifiedList(apps.map { .init(condition: .init(appBundleId: $0), actions: [.pin(.on)]) })
        try await withTheWindow(settings, at: .rules) { model, mouse in
            @MainActor func order() -> [String?] { model.store.settings.windowRules.map(\.condition.appBundleId) }
            let (start, end) = (try mouse.middle(of: apps[0]), try mouse.middle(of: apps[1]))
            try await mouse.drag(from: start, to: end)
            assertEquals(order(), apps) // Until it's let go
            try await mouse.release(at: end)
            assertEquals(order(), [apps[1], apps[0], apps[2]])
            #expect(model.rules.open == nil)
            try await Task.sleep(for: .milliseconds(600)) // It has settled
            try await mouse.click(try mouse.middle(of: apps[2]))
            assertEquals(model.rules.open, model.store.settings.windowRules.lastId.map { .rule($0) })
        }
    }

    /// A free key and one that does something, with the modifier keys that are chosen: first ⌃⌥, then ⇧ is clicked too
    @Test func testTheMousePressesTheDrawnKeys() async throws {
        try await withTheWindow(at: .shortcuts) { model, mouse in
            try await mouse.click(try mouse.middle(of: KeyLabels.label(.f5)))
            assertEquals(model.keyboard.open, .chord(KeyChord([.control, .option], .f5)))
            model.keyboard.close()
            try await Task.sleep(for: .milliseconds(600)) // The keyboard is large again
            try await mouse.click(try mouse.middle(of: KeyLabels.label(.shift)))
            try await mouse.click(try mouse.middle(of: KeyLabels.label(.leftArrow)))
            assertEquals(model.keyboard.open, .chord(KeyChord([.control, .option, .shift], .leftArrow)))
        }
    }

    /// Both ways to a new shortcut are there, in the smallest window too: what a free key does, and the keys for something. They are menus, which
    /// a test doesn't open (see ``WindowMouse``)
    @Test(arguments: [WindowController.smallest, CGSize(width: 1280, height: 860)])
    func testAFreeKeyOffersAShortcut(in size: CGSize) async throws {
        try await withTheWindow(at: .shortcuts, size: size) { model, mouse in
            let window = CGRect(origin: .zero, size: size)
            #expect(window.contains(try mouse.frame(of: "Add Shortcut")))
            try await mouse.click(try mouse.middle(of: KeyLabels.label(.f5)))
            assertEquals(model.keyboard.open, .chord(KeyChord([.control, .option], .f5)))
            try await Task.sleep(for: .milliseconds(600)) // The column has come in
            #expect(window.contains(try mouse.frame(of: "Choose what it does")))
            #expect(window.contains(try mouse.frame(of: "Add Shortcut"))) // Without room for its words it still has its name
        }
    }

    /// Once it's chosen what the shortcut does, the keys that are pressed on the real keyboard are its keys
    @Test func testAnActionGetsTheKeysThatArePressed() async throws {
        try await withTheWindow(at: .shortcuts) { model, mouse in
            let before = model.store.settings.modes[0].shortcuts.count
            model.keyboard.record(.new(.balanceSizes))
            try mouse.press(.f5, [.control, .option])
            assertEquals(model.keyboard.recording, nil)
            let shortcuts = model.store.settings.modes[0].shortcuts
            assertEquals(shortcuts.count, before + 1)
            assertEquals(shortcuts.last?.chord, KeyChord([.control, .option], .f5))
            assertEquals(shortcuts.last.map { Array($0.actions) }, [.balanceSizes])
        }
    }

    /// A window that was closed while it was dragged: the map has no column that could say why nothing moved
    @Test func testARefusalIsShownOnTheMap() async throws {
        try await withTheWindow(at: .workspaces) { model, mouse in
            #expect(model.open(Desk.shared.picture) == nil)
            model.run(.moveWindow(99, toWorkspace: "b"))
            for _ in 0 ..< 100 where model.refusal == nil { try await Task.sleep(for: .milliseconds(20)) }
            let refusal = try #require(model.refusal)
            #expect(!refusal.isEmpty)
            try await Task.sleep(for: .milliseconds(400))
            let note = try mouse.frame(of: refusal)
            #expect(CGRect(x: 0, y: 0, width: 1280, height: 860).contains(note) && note.minY > 700, "\(note)")
            model.go(to: .rules)
            #expect(model.refusal == nil) // The user went on
        }
    }
}

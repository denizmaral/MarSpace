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
        _ settings: AppBundle.Settings = .defaults, updates: UpdateController = .shared, at place: WindowPlace, size: CGSize = CGSize(width: 1280, height: 860),
        _ body: (WindowModel, WindowMouse) async throws -> Void,
    ) async throws {
        let controller = WindowController(store: SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in }), updates: updates, defaults: defaults)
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

    /// The way of a click on the notification: from another page to the row, which is far down, and that it's there says that it can be clicked. The look and
    /// an opened workspace have a column that scrolls too, and it's still there while the page of the setting comes in
    @Test(arguments: [WindowPlace.rules, .look, .workspaces])
    func testAClickChecksForANewVersion(from place: WindowPlace) async throws {
        let world = UpdateWorld()
        let updates = world.updates()
        try await withTheWindow(updates: updates, at: place) { model, mouse in
            if place == .workspaces {
                model.comeCloser(to: try #require(Desk.shared.picture.focusedWorkspace?.name))
                try await Task.sleep(for: .milliseconds(400)) // Its column has come in
                #expect(model.open(Desk.shared.picture) != nil)
            }
            model.go(toSetting: .updates)
            try await Task.sleep(for: .milliseconds(400)) // The page has come in
            try await mouse.click(try mouse.middle(of: "Check Now"))
            await world.settle()
            assertEquals(world.checks, [.now])
        }
        await world.end(updates)
    }

    /// The last one of the look, which is below the smallest window, and from a page that scrolls to settings too
    @Test func testTheWindowGoesToASettingOfTheLook() async throws {
        var settings = AppBundle.Settings.defaults
        settings.appearance.focusBorder.isEnabled = true
        let size = WindowController.smallest
        try await withTheWindow(settings, at: .behavior, size: size) { model, mouse in
            model.go(toSetting: .borderCorners)
            try await Task.sleep(for: .milliseconds(400)) // The page has come in
            let row = try mouse.frame(of: SettingItem.borderCorners.title)
            #expect(CGRect(origin: .zero, size: size).contains(row), "\(row)")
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

    /// First the key, then what it does
    @Test(arguments: [WindowController.smallest, CGSize(width: 1280, height: 860)])
    func testAFreeKeyGetsAShortcut(in size: CGSize) async throws {
        try await withTheWindow(at: .shortcuts, size: size) { model, mouse in
            try await mouse.click(try mouse.middle(of: KeyLabels.label(.f5)))
            assertEquals(model.keyboard.open, .chord(KeyChord([.control, .option], .f5)))
            try await Task.sleep(for: .milliseconds(600)) // The column has come in
            #expect(CGRect(origin: .zero, size: size).contains(try mouse.frame(of: "Add Shortcut"))) // Without room for its words it still has its name
            try await mouse.click(try mouse.middle(of: "Choose what it does"))
            try await choose("focus left", "Focus left", model, mouse, size)
            assertEquals(model.keyboard.recording, nil) // It has its keys
            try assertTheLastShortcut(model, KeyChord([.control, .option], .f5), .focus(.left))
        }
    }

    /// First what it does, then its keys: those that are pressed on the real keyboard
    @Test(arguments: [WindowController.smallest, CGSize(width: 1280, height: 860)])
    func testAnActionGetsTheKeysThatArePressed(in size: CGSize) async throws {
        try await withTheWindow(at: .shortcuts, size: size) { model, mouse in
            try await mouse.click(try mouse.middle(of: "Add Shortcut"))
            try await choose("minimize", "Minimize the window", model, mouse, size)
            assertEquals(model.keyboard.recording, .new(.minimizeWindow))
            try mouse.press(.f5, [.control, .option])
            assertEquals(model.keyboard.recording, nil)
            try assertTheLastShortcut(model, KeyChord([.control, .option], .f5), .minimizeWindow)
        }
    }

    /// The list that is there before anything is typed fits into the window, and so does what was found
    private func choose(_ query: String, _ title: String, _ model: WindowModel, _ mouse: WindowMouse, _ size: CGSize) async throws {
        let search = try #require(model.search)
        try await Task.sleep(for: .milliseconds(400)) // It has come in
        let window = CGRect(origin: .zero, size: size)
        #expect(window.contains(try mouse.frame(of: try #require(ActionKind.sections.first).title)))
        #expect(window.contains(try mouse.frame(of: ActionKind.focus.title)))
        search.query = query
        try await Task.sleep(for: .milliseconds(200))
        try await mouse.click(try mouse.middle(of: title))
        #expect(model.search == nil)
    }

    private func assertTheLastShortcut(_ model: WindowModel, _ chord: KeyChord, _ action: Action) throws {
        let shortcut = try #require(model.store.settings.modes[0].shortcuts.last)
        assertEquals(shortcut.chord, chord)
        assertEquals(Array(shortcut.actions), [action])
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

@testable import AppBundle
import Common
import Foundation
import HotKey
import Observation
import Synchronization
import Testing

/// "All fine" is what each owner says, and the views hear when one of them changes its mind
@MainActor
@Suite(.serializedGlobally)
struct HealthTest {
    private let engine = EngineState()

    init() {
        setUpWorkspacesForTests()
        engine.mayControlWindows = true
    }

    private func health(_ store: SettingsStore? = nil) -> Health {
        Health.now(engine: engine, store: store ?? self.store(), nameOfApp: { "App \($0)" })
    }

    private func store(_ settings: Settings = Settings(), _ repository: SettingsRepository? = nil) -> SettingsStore {
        SettingsStore(settings: settings, repository: repository, applyToEngine: { _ in })
    }

    /// - Returns: whether a view that shows the health hears about the change
    private func isTold(_ store: SettingsStore, of change: () async throws -> Void) async rethrows -> Bool {
        let told = Mutex(false)
        withObservationTracking { _ = health(store) } onChange: { told.withLock { $0 = true } }
        try await change()
        return told.withLock { $0 }
    }

    @Test func testNothingIsWrong() {
        var settings = Settings()
        settings.modes[0].shortcuts = [Settings.Shortcut(chord: KeyChord([.option], .b), actions: [.balanceSizes])]
        TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        Desk.shared.takePicture()
        let health = health(store(settings))
        assertEquals(health.title, "All fine")
        assertEquals(health.facts, ["\(aeroSpaceAppName) may move windows", "The shortcut works", "Every app answers", "1 monitor, 1 workspace with windows"])
    }

    @Test func testWithoutThePermission() async {
        let store = store()
        #expect(await isTold(store) { engine.mayControlWindows = false })
        assertEquals(health(store).troubles, [.noPermission])
        #expect(Health.needsTheUser(engine: engine, store: store))
    }

    @Test func testWhileItIsOff() async {
        let store = store()
        #expect(await isTold(store) { engine.isEnabled = false })
        assertEquals(health(store).title, "Off")
        assertEquals(health(store).troubles, []) // The user wants it so
    }

    /// No key does anything, no rule runs and no app is asked: nothing is said about them
    @Test func testWhatIsFineWhileItIsOff() {
        var settings = Settings()
        settings.modes[0].shortcuts = [Settings.Shortcut(chord: KeyChord([.option], .b), actions: [.balanceSizes])]
        settings.windowRules = [Settings.WindowRule(actions: [.balanceSizes])]
        engine.isEnabled = false
        Desk.shared.takePicture()
        assertEquals(health(store(settings)).facts, ["\(aeroSpaceAppName) may move windows", "1 monitor, 0 workspaces with windows"])
    }

    /// "Add Rule" makes a rule without an action: it's no problem, and it doesn't work either
    @Test(arguments: [([], []), ([.balanceSizes], ["The shortcut works", "The rule can run"])] as [(IdentifiedList<Action>, [String])])
    func testWhatHasNoActionYetIsNotFine(_ actionsOfTheOthers: IdentifiedList<Action>, _ expected: [String]) {
        var settings = Settings()
        settings.modes[0].shortcuts = [
            Settings.Shortcut(chord: KeyChord([.option], .a), actions: []), Settings.Shortcut(chord: KeyChord([.option], .b), actions: actionsOfTheOthers),
        ]
        settings.windowRules = [Settings.WindowRule(actions: []), Settings.WindowRule(actions: actionsOfTheOthers)]
        let health = health(store(settings))
        assertEquals(health.troubles, [])
        assertEquals(health.facts.filter { $0.contains("shortcut") || $0.contains("rule") }, expected)
    }

    /// What has a problem isn't among what works
    @Test func testAProblemOfTheSettings() async {
        let store = store()
        #expect(await isTold(store) {
            store.update { $0.modes[0].shortcuts = [Settings.Shortcut(chord: KeyChord([.option], .b), actions: [.custom("focus nowhere")])] }
        })
        let health = health(store)
        assertEquals(health.troubles.map(\.message), ["\(KeyLabels.symbols(KeyChord([.option], .b))): Can't parse 'nowhere'."])
        assertEquals(health.title, "1 problem")
        #expect(!health.facts.contains("The shortcut works"))
        #expect(Health.needsTheUser(engine: engine, store: store))
    }

    @Test func testASaveThatWorksAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "HealthTest-\(UUID().uuidString)")
        try Data().write(to: folder) // A file where the folder has to be
        let store = store(Settings(), SettingsRepository(directory: folder))
        #expect(try await isTold(store) {
            store.update { $0.appearance.gaps.innerHorizontal = 11 }
            for _ in 0 ..< 200 where store.fileProblem == nil { try await Task.sleep(for: .milliseconds(10)) }
        })
        assertEquals(health(store).troubles, [store.fileProblem].filterNotNil().map(Health.Trouble.settingsFile))
        assertEquals(health(store).title, "1 problem")
        try FileManager.default.removeItem(at: folder)
        store.update { $0.appearance.gaps.innerHorizontal = 12 }
        for _ in 0 ..< 200 where store.fileProblem != nil { try await Task.sleep(for: .milliseconds(10)) }
        assertEquals(health(store).title, "All fine")
    }

    /// It answers again by itself, or is force-quit: no sign in the menu bar comes and goes for it
    @Test func testAnAppThatDoesNotAnswer() async throws {
        let store = store()
        let answers = AppAnswers(pid: 7, engine: engine, deadline: .milliseconds(20), appName: { "App 7" }, probe: { _ in }, didRecover: {})
        #expect(try await isTold(store) {
            _ = try await answers.answer(.cancellable, orElse: { 0 }) {
                try await Task.sleep(for: .seconds(5))
                return 1
            }
        })
        assertEquals(health(store).troubles, [.noAnswer(7, app: "App 7")])
        #expect(!Health.needsTheUser(engine: engine, store: store))
        answers.appDidEnd()
        assertEquals(health(store).title, "All fine")
    }

    /// A click on a problem opens what it's about. A step back closes the list first
    @Test func testAProblemLeadsToItsPlace() {
        var settings = Settings()
        settings.modes[0].shortcuts = [Settings.Shortcut(chord: KeyChord([.option], .b), actions: [.custom("focus nowhere")])]
        settings.windowRules = [Settings.WindowRule(actions: [.custom("focus nowhere")])]
        let store = store(settings)
        let model = WindowModel(store: store)
        model.toggleHealth()
        model.stepBack()
        #expect(!model.isHealthShown)

        model.toggleHealth()
        model.show(.shortcut(settings.modes[0].shortcuts.ids[0]))
        #expect(!model.isHealthShown)
        assertEquals(model.keyboard.open, .chord(KeyChord([.option], .b)))
        model.show(.windowRule(settings.windowRules.ids[0]))
        assertEquals(model.rules.open, .rule(settings.windowRules.ids[0]))
        model.show(.automation(.modeChange))
        assertEquals(model.rules.open, .event(.modeChange))
        model.show(.workspace("a"))
        assertEquals(model.place, .behavior)
    }
}

@testable import AppBundle
import Common
import Foundation
import Testing

/// Which rule is open beside the list, and when a changed one runs on the open windows
@MainActor
@Suite(.serializedGlobally)
final class RulesModelTest {
    private let store: SettingsStore
    private let undoManager = UndoManager()
    private let model: RulesModel
    private let recorder = Recorder()

    @MainActor
    private final class Recorder { var ran: [RulesModel.RuleID] = [] }

    init() {
        setUpWorkspacesForTests()
        var settings = Settings()
        settings.windowRules = ["mail", "notes", "music"].map { Self.rule($0) }.reduce(into: []) { $0.append($1) }
        store = SettingsStore(settings: settings, repository: nil, applyToEngine: { _ in })
        undoManager.groupsByEvent = false
        store.undoManager = undoManager
        model = RulesModel(store: store) { [recorder] in recorder.ran.append($0) }
    }

    private static func rule(_ app: String) -> Settings.WindowRule {
        Settings.WindowRule(condition: .init(appBundleId: app), actions: [.moveWindowToWorkspace("1")])
    }

    private var ids: [RulesModel.RuleID] { store.settings.windowRules.ids }
    private var apps: [String?] { store.settings.windowRules.map(\.condition.appBundleId) }

    /// One step of undo per block, as one event of the window makes it
    private func event(_ action: () -> Void) {
        undoManager.beginUndoGrouping()
        action()
        undoManager.endUndoGrouping()
    }

    private func change(_ id: RulesModel.RuleID) {
        event { store.update("Change") { $0.windowRules[id: id]?.actions = [.moveWindowToWorkspace("2")] } }
    }

    @Test func testAChangedRuleRunsOnceItIsLeft() {
        model.show(.rule(ids[0]))
        #expect(!model.isChanged)
        change(ids[0])
        #expect(model.isChanged)
        assertEquals(recorder.ran, []) // Not while it's edited
        model.show(.rule(ids[1]))
        assertEquals(recorder.ran, [ids[0]])
        change(ids[1])
        model.close()
        assertEquals(recorder.ran, [ids[0], ids[1]])
        #expect(!model.isChanged)
        model.close() // Not twice
        assertEquals(recorder.ran.count, 2)
    }

    @Test func testARuleThatWasOnlyLookedAtDoesntRun() {
        model.show(.rule(ids[0]))
        model.show(.event(.startup))
        model.close()
        assertEquals(recorder.ran, [])
    }

    /// Changed back, it's what it was
    @Test func testAChangeThatWasUndoneDoesntRun() {
        model.show(.rule(ids[0]))
        change(ids[0])
        undoManager.undo()
        model.close()
        assertEquals(recorder.ran, [])
    }

    @Test func testARuleThatIsGoneIsClosed() {
        let id = ids[0]
        model.show(.rule(id))
        change(id)
        event { model.remove(id) }
        assertEquals(model.open, nil)
        assertEquals(apps, ["notes", "music"])
        store.undoRemoval()
        assertEquals(apps, ["mail", "notes", "music"])
        assertEquals(recorder.ran, [])

        event { model.addRule(for: "calendar") }
        assertEquals(model.open, ids.last.map { .rule($0) })
        undoManager.undo()
        assertEquals(model.open, nil)
        model.close()
        assertEquals(recorder.ran, [])
    }

    @Test(arguments: [(0, 2, ["notes", "music", "mail"]), (0, 1, ["notes", "mail", "music"]), (2, 0, ["music", "mail", "notes"]), (1, 1, ["mail", "notes", "music"])])
    func testARuleIsMoved(from: Int, to: Int, after: [String]) {
        event { model.move(ids[from], to: to) }
        assertEquals(apps, after)
    }

    /// The rule of the app gets the workspace, if there is one
    @Test func testAnAppOpensOnAWorkspace() {
        event { model.open("notes", on: "N") }
        event { model.open("calendar", on: "C") }
        assertEquals(apps, ["mail", "notes", "music", "calendar"])
        assertEquals(store.settings.windowRules.map(\.actions), [[.moveWindowToWorkspace("1")], [.moveWindowToWorkspace("N")], [.moveWindowToWorkspace("1")], [.moveWindowToWorkspace("C")]])
        assertEquals(recorder.ran, [ids[1], ids[3]])
    }

    /// Every part comes and goes, and nothing else changes with it
    @Test func testTheConditionsOfARule() {
        for part in Settings.WindowCondition.Part.allCases {
            var condition = Settings.WindowCondition(appBundleId: "mail")
            condition.add(part, workspace: "7")
            assertEquals(Settings.WindowCondition.Part.allCases.filter(condition.has), [part])
            condition.remove(part)
            assertEquals(condition, Settings.WindowCondition(appBundleId: "mail"))
        }
    }
}

/// Where a row that is carried would be dropped
struct ReorderingTest {
    /// The third one is as high as two
    private static let heights: [String: CGFloat] = ["a": 50, "b": 50, "c": 100, "d": 50]

    private func carry(_ row: String, by distance: CGFloat) -> Reordering<String> {
        var reordering = Reordering(row, in: ["a", "b", "c", "d"], heights: Self.heights)
        reordering.carry(by: distance)
        return reordering
    }

    @Test(arguments: [
        ("a", 20, "abcd", 20), ("a", 30, "bacd", -20), ("a", 120, "bcad", -30), ("a", 900, "bcda", 700),
        ("d", -40, "abcd", -40), ("d", -60, "abdc", 40), ("d", -900, "dabc", -700), ("c", -60, "acbd", -10), ("c", 0, "abcd", 0),
    ] as [(String, CGFloat, String, CGFloat)])
    func testTheOthersMakeRoom(row: String, distance: CGFloat, order: String, offset: CGFloat) {
        let reordering = carry(row, by: distance)
        assertEquals(reordering.order.joined(), order)
        assertEquals(reordering.offset, offset)
        assertEquals(reordering.index, order.firstIndex(of: Character(row)).map { order.distance(from: order.startIndex, to: $0) })
    }
}

struct ActionSummaryTest {
    @Test func testActionsOneAfterTheOther() {
        assertEquals([Action]().summary, "Does nothing yet")
        assertEquals([Action.popOut(.on), .pin(.on), .custom("Exec -now")].summary, "Pop the window out, then pin the window, then Exec -now")
    }
}

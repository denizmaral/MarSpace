@testable import AppBundle
import Foundation
import Testing

/// The window looks its rows and their problems up by id: the lookups find what a pass over the list found
@MainActor
@Suite(.serializedGlobally)
struct SettingsLookupTest {
    @Test func testIdsFindTheirElementsAfterEveryChange() {
        var list: IdentifiedList<String> = ["a", "b", "c", "d"]
        func expectConsistent(_ step: String) {
            for (index, id) in list.ids.enumerated() {
                #expect(list.index(of: id) == index, "\(step)")
                #expect(list[id: id] == list[index], "\(step)")
            }
        }
        expectConsistent("init")
        let removedId = list.ids[1]
        list[id: removedId] = nil
        #expect(list.index(of: removedId) == nil)
        #expect(list[id: removedId] == nil)
        expectConsistent("remove by id")
        list.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        expectConsistent("move")
        list.sort()
        expectConsistent("sort")
        list.swapAt(0, 2)
        expectConsistent("swap")
        list.reverse() // Through swapAt
        expectConsistent("reverse")
        list.append("e")
        list.insert("f", at: 0)
        expectConsistent("append and insert")
        let removed = list.ids[2]
        list.remove(at: 2)
        #expect(list.index(of: removed) == nil)
        expectConsistent("remove at")
        list.removeAll { $0 == "e" }
        expectConsistent("remove all")
        list[0] = "changed" // In place: keeps its id
        expectConsistent("change in place")
    }

    /// A rule keeps its problem when the rules are sorted: another one has its index then
    @Test func testAProblemIsFoundByItsRuleAfterTheRulesWereSorted() {
        let store = SettingsStore(repository: nil, applyToEngine: { _ in })
        store.update {
            $0.windowRules = [
                Settings.WindowRule(condition: .init(windowTitlePattern: "(unclosed"), actions: [.focus(.left)]),
                Settings.WindowRule(condition: .init(appBundleId: "com.apple.mail"), actions: [.focus(.left)]),
            ]
        }
        let (broken, fine) = (store.settings.windowRules.ids[0], store.settings.windowRules.ids[1])
        store.update { $0.windowRules.move(fromOffsets: [0], toOffset: 2) }
        #expect(store.settings.windowRules.ids == [fine, broken])
        #expect(store.compiled.problems(at: .windowRule(broken)).map(\.location) == ["Window rules › 2"])
        #expect(store.compiled.problems(at: .windowRule(fine)).isEmpty)
    }
}

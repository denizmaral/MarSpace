@testable import AppBundle
import AppKit
import Common
import Testing

/// The rows of a list that uses sideways swipes are known by their custom actions (see isInRowWithSwipeActions)
@Suite
struct SwipeActionsTest {
    private func element(_ raw: [String: Any]) -> [String: Json] { Json.newOrDieRecursive(raw).asDictOrDie }

    /// What Mail and a plain NSTableView with row actions report (macOS 27)
    private func text(inRowWith actions: [String]) -> [String: Any] {
        let row: [String: Any] = ["AXRole": kAXRowRole, "Aero.actionNames": actions, "AXParent": ["AXRole": kAXTableRole]]
        return ["AXRole": kAXStaticTextRole, "AXParent": ["AXRole": kAXCellRole, "AXParent": row]]
    }

    @Test func testTheRowHasSwipeActions() {
        #expect(element(text(inRowWith: ["Name:Delete\nTarget:0x0\nSelector:(null)"])).isInRowWithSwipeActions)
        #expect(element(text(inRowWith: [kAXShowMenuAction, "Name:Delete\nTarget:0x0\nSelector:(null)"])).isInRowWithSwipeActions)
    }

    @Test func testTheRowHasNone() {
        #expect(!element(text(inRowWith: [])).isInRowWithSwipeActions)
        #expect(!element(text(inRowWith: ["AXShowDefaultUI", "AXShowAlternateUI"])).isInRowWithSwipeActions) // The sidebar of Mail
    }

    @Test func testNotInARow() {
        let window: [String: Any] = ["AXRole": kAXWindowRole, "Aero.actionNames": ["Name:Delete"]]
        #expect(!element(["AXRole": kAXGroupRole, "AXParent": window]).isInRowWithSwipeActions)
        #expect(!element(["AXRole": kAXGroupRole]).isInRowWithSwipeActions) // It doesn't tell its parent
    }
}

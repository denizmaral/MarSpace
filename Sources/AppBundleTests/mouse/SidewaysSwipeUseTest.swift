@testable import AppBundle
import AppKit
import Common
import Testing

/// Where an app uses a sideways swipe, it keeps it: what the accessibility API shows of that (see SidewaysSwipeUse)
@Suite
struct SidewaysSwipeUseTest {
    private func element(_ raw: [String: Any]) -> [String: Json] { Json.newOrDieRecursive(raw).asDictOrDie }

    /// What Mail and a plain NSTableView with row actions report (macOS 27)
    private func text(inRowWith actions: [String], in table: [String: Any] = ["AXRole": kAXTableRole]) -> [String: Any] {
        let row: [String: Any] = ["AXRole": kAXRowRole, "Aero.actionNames": actions, "AXParent": table]
        return ["AXRole": kAXStaticTextRole, "AXParent": ["AXRole": kAXCellRole, "AXParent": row]]
    }

    /// A table in a scroll area of a window, like the list view of Finder (macOS 27.2)
    private func table(horizontalScrollBar: [String: Any]?) -> [String: Any] {
        var scrollArea: [String: Any] = ["AXRole": kAXScrollAreaRole, "AXParent": ["AXRole": kAXWindowRole]]
        scrollArea[kAXHorizontalScrollBarAttribute] = horizontalScrollBar
        return ["AXRole": kAXTableRole, "AXParent": scrollArea]
    }

    @Test func testTheRowHasSwipeActions() {
        #expect(element(text(inRowWith: ["Name:Delete\nTarget:0x0\nSelector:(null)"])).sidewaysSwipeUse == .rowActions)
        #expect(element(text(inRowWith: [kAXShowMenuAction, "Name:Delete\nTarget:0x0\nSelector:(null)"])).sidewaysSwipeUse == .rowActions)
    }

    @Test func testTheRowHasNone() {
        #expect(element(text(inRowWith: [])).sidewaysSwipeUse == nil)
        #expect(element(text(inRowWith: ["AXShowDefaultUI", "AXShowAlternateUI"])).sidewaysSwipeUse == nil) // The sidebar of Mail
    }

    /// The list view of Finder in a narrow window: past a row without swipe actions, the list scrolls sideways
    @Test func testTheContentScrollsSideways() {
        let scrollBar: [String: Any] = ["AXRole": kAXScrollBarRole, "AXEnabled": true]
        #expect(element(text(inRowWith: [], in: table(horizontalScrollBar: scrollBar))).sidewaysSwipeUse == .sidewaysScrolling)
    }

    /// A scroll view that doesn't hide its scroll bars shows a disabled one where its content fits
    @Test func testTheContentFits() {
        let scrollBar: [String: Any] = ["AXRole": kAXScrollBarRole, "AXEnabled": false]
        #expect(element(text(inRowWith: [], in: table(horizontalScrollBar: scrollBar))).sidewaysSwipeUse == nil)
    }

    /// Only an app that says that the scroll bar can't scroll moves the columns over it
    @Test func testAScrollBarThatDoesntTellScrolls() {
        let scrollBar: [String: Any] = ["AXRole": kAXScrollBarRole]
        #expect(element(text(inRowWith: [], in: table(horizontalScrollBar: scrollBar))).sidewaysSwipeUse == .sidewaysScrolling)
    }

    /// Terminal, the lists of Mail: a vertical scroll bar only
    @Test func testTheContentScrollsUpAndDownOnly() {
        #expect(element(text(inRowWith: [], in: table(horizontalScrollBar: nil))).sidewaysSwipeUse == nil)
    }

    /// The 3D view of a web app in Firefox (macOS 27.2): a group in the web area without scroll bars, in the scroll area of
    /// the page that tells no scroll bars at all. The role is written as the apps report it, not as `Ax.webAreaRole`: the test
    /// checks the constant too
    @Test func testWebContent() {
        let page: [String: Any] = ["AXRole": kAXScrollAreaRole, "AXParent": ["AXRole": kAXWindowRole]]
        let view: [String: Any] = ["AXRole": kAXGroupRole, "AXSubrole": "AXApplicationGroup", "AXParent": ["AXRole": "AXWebArea", "AXParent": page]]
        #expect(element(["AXRole": kAXImageRole, "AXParent": view]).sidewaysSwipeUse == .webContent)
    }

    @Test func testNothingUsesIt() {
        let window: [String: Any] = ["AXRole": kAXWindowRole, "Aero.actionNames": ["Name:Delete"]]
        #expect(element(["AXRole": kAXGroupRole, "AXParent": window]).sidewaysSwipeUse == nil)
        #expect(element(["AXRole": kAXGroupRole]).sidewaysSwipeUse == nil) // It doesn't tell its parent
    }
}

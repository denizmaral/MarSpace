@testable import AppBundle
import Testing

struct MenuBarStyleTest {
    /// A style that is gone becomes the one that says the same: nobody ends up with another kind of menu bar item
    @Test(arguments: [
        ("monospacedText", MenuBarStyle.systemText), ("squares", .workspaceApps), ("matrix", .skyline), ("heft", .skyline), ("i3", .pills), ("i3Ordered", .pills),
    ])
    func testASavedStyleThatIsGone(saved: String, style: MenuBarStyle) {
        #expect(MenuBarStyle(saved: saved) == style)
    }

    @Test func testNoSavedStyleOrAnUnknownOne() {
        #expect(MenuBarStyle(saved: nil) == .systemText)
        #expect(MenuBarStyle(saved: "a style of a newer MarSpace") == .systemText)
    }

    @Test(arguments: MenuBarStyle.allCases)
    func testASavedStyleIsReadBack(style: MenuBarStyle) {
        #expect(MenuBarStyle(saved: style.rawValue) == style)
    }
}

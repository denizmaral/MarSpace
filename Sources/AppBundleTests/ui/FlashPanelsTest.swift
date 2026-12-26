@testable import AppBundle
import Common
import Testing

/// With a stand-in for the panels: nothing is on the screen
@MainActor
struct FlashPanelsTest {
    @MainActor private final class Panel {
        var item: String? = nil
    }

    @MainActor private final class World {
        var fades: [(panels: [Panel], complete: @MainActor () -> Void)] = []
        lazy var flashes = FlashPanels<Panel>(
            make: { Panel() },
            remove: { $0.item = nil },
            fadeOut: { [unowned self] in fades.append(($0, $1)) },
        )
        var shown: [String] { flashes.panels.compactMap(\.item) }
        func flash(_ items: String...) { flashes.flash(items) { $0.item = $1 } }
    }

    @Test func testThePanelsGoWhenTheyHaveFadedOut() {
        let world = World()
        world.flash("a", "b")
        assertEquals(world.shown, ["a", "b"])
        assertEquals(world.fades.map(\.panels.count), [2])
        world.fades[0].complete()
        assertEquals(world.shown, [])
    }

    /// Recorded: macOS completes the first fade in the moment in which the second one replaces it. The panels were gone at once
    @Test func testAFadeThatIsReplacedRemovesNothing() {
        let world = World()
        world.flash("a", "b")
        world.flash("c")
        assertEquals(world.shown, ["c"]) // The one that isn't needed anymore doesn't wait
        world.fades[0].complete()
        assertEquals(world.shown, ["c"])
        world.fades[1].complete()
        assertEquals(world.shown, [])
        assertEquals(world.flashes.panels.count, 2) // Used again
    }
}

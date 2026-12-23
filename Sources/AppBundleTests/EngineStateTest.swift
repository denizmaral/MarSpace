@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct EngineStateTest {
    /// The menu bar item is drawn again after every change, not only after the first one
    @Test func testEveryChangeIsToldAfterIt() async {
        let engine = EngineState()
        var told: [Bool] = []
        afterEveryChange(of: { _ = engine.isEnabled }) { told.append(engine.isEnabled) }
        for isEnabled in [false, true, false] {
            engine.isEnabled = isEnabled
            let count = told.count
            for _ in 0 ..< 1000 where told.count == count { await Task.yield() }
        }
        assertEquals(told, [false, true, false])
    }
}

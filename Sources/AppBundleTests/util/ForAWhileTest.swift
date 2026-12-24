@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct ForAWhileTest {
    @Test func testItGoesAwayByItself() async throws {
        let told = ForAWhile<String>(.milliseconds(20))
        told.show("a")
        assertEquals(told.value, "a")
        for _ in 0 ..< 500 where told.value != nil { try await Task.sleep(for: .milliseconds(10)) }
        assertEquals(told.value, nil)
    }

    /// The time of the first one is up while the main actor is busy, and the second one is told before the first one could be cleared
    @Test func testTheLastOneCounts() async {
        let told = ForAWhile<String>(.milliseconds(500))
        told.show("a")
        for _ in 0 ..< 5 { await Task.yield() } // Its time runs
        keepBusy(for: 0.7)
        told.show("b")
        for _ in 0 ..< 20 { await Task.yield() }
        assertEquals(told.value, "b")
        told.clear()
        assertEquals(told.value, nil)
    }

    private func keepBusy(for seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
}

import Common
import Testing

struct StackTraceTest {
    @inline(never) private func whereItWasTaken() -> StackTrace { .now }

    /// The names are looked up later, somewhere else: they are still those of the place where it was taken
    @Test func testItNamesThePlaceWhereItWasTaken() {
        let trace = whereItWasTaken()
        let lines = trace.description.split(separator: "\n")
        #expect(lines.contains { $0.contains("whereItWasTaken") }, "\(trace)")
        #expect(lines.count > 1)
    }
}

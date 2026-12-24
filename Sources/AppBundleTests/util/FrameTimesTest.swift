@testable import AppBundle
import Common
import Testing

struct FrameTimesTest {
    /// A display that shows a frame every 10 ms, and the calls that came for them
    private func times(_ calls: [Double]) -> FrameTimes {
        var times = FrameTimes()
        for call in calls { times.frame(at: call / 1000, next: (call + 10) / 1000) }
        return times
    }

    @Test func testAFrameThatComesAfterItsTimeIsLate() {
        let even = times([0, 10, 20, 31, 40])
        assertEquals([even.frames, even.late], [4, 0])
        let blocked = times([0, 10, 40, 50, 70]) // Nothing at 20 and 30, nor at 60
        assertEquals([blocked.frames, blocked.late], [4, 2])
        #expect(abs(blocked.longest - 0.03) < 0.0001)
        #expect(abs(blocked.total - 0.07) < 0.0001)
        assertEquals(times([5]).frames, 0) // One call is no frame time
    }

    /// The display shows fewer frames when little moves: that's no late frame
    @Test func testAnotherRateIsNotLate() {
        var times = FrameTimes()
        for (time, next) in [(0.0, 0.008), (0.008, 0.024), (0.024, 0.040)] { times.frame(at: time, next: next) }
        assertEquals([times.frames, times.late], [2, 0])
    }
}

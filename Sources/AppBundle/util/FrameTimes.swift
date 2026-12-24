import AppKit
import Common

/// How evenly the frames of a motion came. SwiftUI makes each frame on the main thread, which the display calls for every one: a call that comes
/// late is a frame that wasn't there in time
struct FrameTimes {
    private(set) var frames = 0
    /// Of the frames, those that came after the display had shown the one before once more
    private(set) var late = 0
    /// Of the frames, those for which the thread worked longer than the display gives it. The other late ones waited for the processor, which
    /// other programs had
    private(set) var overworked = 0
    private(set) var longest: TimeInterval = 0
    private(set) var longestWork: TimeInterval = 0
    private(set) var total: TimeInterval = 0
    private var last: (time: TimeInterval, next: TimeInterval, work: TimeInterval)? = nil

    /// - Parameters:
    ///   - next: when the display wants the one after this one: it tells it with each, since its rate changes
    ///   - work: how long the thread has worked since it exists
    mutating func frame(at time: TimeInterval, next: TimeInterval, work: TimeInterval) {
        if let last {
            frames += 1
            total += time - last.time
            longest = max(longest, time - last.time)
            longestWork = max(longestWork, work - last.work)
            let given = last.next - last.time
            if time - last.next > given / 2 { late += 1 }
            if work - last.work > given { overworked += 1 }
        }
        last = (time, next, work)
    }
}

/// Measures the frames of one motion for the perf log, from its start to ``end()``
@MainActor
final class FrameWatch: NSObject {
    private let name: String
    private(set) var times = FrameTimes()
    private var link: CADisplayLink? = nil

    init(_ name: String, on screen: NSScreen?) {
        self.name = name
        super.init()
        link = screen?.displayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let work = TimeInterval(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / TimeInterval(NSEC_PER_SEC)
        times.frame(at: link.timestamp, next: link.targetTimestamp, work: work)
        if times.total > Self.limit { end() }
    }

    /// No motion takes that long: whoever began it is gone, e.g. the window was closed meanwhile
    private static let limit: TimeInterval = 2

    /// The display link holds its target, and runs until this
    func end() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        let message = "motion \(name): frames=\(times.frames) late=\(times.late) overworked=\(times.overworked) longestMs=\(Int((times.longest * 1000).rounded())) longestWorkMs=\(Int((times.longestWork * 1000).rounded()))"
        if times.longestWork > Self.longestWork {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }

    /// The work for one frame, not the wait for a processor that other programs have. A picture that stays for three frames of a display with 60 Hz
    /// is seen as a jump. The zoom of the map took up to 36 ms on a Mac with a load of 800 (`dev-docs/window-architecture.md`, "Measured")
    private static let longestWork: TimeInterval = 3 / 60
}

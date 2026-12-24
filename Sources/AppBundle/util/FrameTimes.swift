import AppKit
import Common

/// How evenly the frames of a motion came. SwiftUI makes each frame on the main thread, which the display calls for every one: a call that comes
/// late is a frame that wasn't there in time
struct FrameTimes {
    private(set) var frames = 0
    /// Of the frames, those that came after the display had shown the one before once more
    private(set) var late = 0
    private(set) var longest: TimeInterval = 0
    private(set) var total: TimeInterval = 0
    private var last: (time: TimeInterval, next: TimeInterval)? = nil

    /// - Parameter next: when the display wants the one after this one: it tells it with each, since its rate changes
    mutating func frame(at time: TimeInterval, next: TimeInterval) {
        if let last {
            frames += 1
            total += time - last.time
            longest = max(longest, time - last.time)
            if time - last.next > (last.next - last.time) / 2 { late += 1 }
        }
        last = (time, next)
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
        times.frame(at: link.timestamp, next: link.targetTimestamp)
        if times.total > Self.limit { end() }
    }

    /// No motion takes that long: whoever began it is gone, e.g. the window was closed meanwhile
    private static let limit: TimeInterval = 2

    /// The display link holds its target, and runs until this
    func end() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        let message = "motion \(name): frames=\(times.frames) late=\(times.late) longestMs=\(Int((times.longest * 1000).rounded()))"
        if times.longest > Self.budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }

    private static let budget: TimeInterval = 0.05
}

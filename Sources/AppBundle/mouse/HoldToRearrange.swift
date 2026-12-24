import CoreGraphics

/// When the drag of a window rearranges the layout instead of swapping: once the mouse was held still for a moment
/// (`Config.dragRearrangeDelay`), until the button is released. One rule for a window that is dragged on the screen (``WindowDrag``) and for
/// one on the map (``Hand``). No event comes while the mouse is still: both say again and again where it is (``pollInterval``)
struct HoldToRearrange {
    /// How far the mouse may move while it's held still: a hand isn't steady
    static let stillDistance: CGFloat = 8
    static let pollInterval: Duration = .milliseconds(30)

    private(set) var isRearranging = false
    /// Where the mouse came to rest, and when
    private var still: (point: CGPoint, since: ContinuousClock.Instant)? = nil

    /// The mouse was seen with the button down
    var hasBegun: Bool { still != nil }

    @MainActor
    mutating func mouse(isAt pointer: CGPoint, _ now: ContinuousClock.Instant) {
        if let still, (pointer - still.point).vectorLength <= Self.stillDistance {
            if now - still.since >= config.dragRearrangeDelay { isRearranging = true }
        } else {
            still = (pointer, now)
        }
    }
}

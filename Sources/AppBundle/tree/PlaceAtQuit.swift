import AppKit
import Common

/// Where a window is left when MarSpace quits. The next start finds a floating window there: nothing else keeps its place
enum PlaceAtQuit: Sendable, Equatable {
    /// A floating window on the screen, or on its way there. The user may have moved it since MarSpace saw it last, e.g. while MarSpace was off
    case whereItIs
    /// A floating window goes there from the corner where it waits for its workspace to be shown
    case outOfTheCorner(Rect)
    /// The next layout would have given it to the floating window
    case given(FloatingFrame)
    /// A tile, or what else MarSpace may have moved: in the middle of its monitor with the size that it had as a floating window. nil: it fills the monitor
    case inTheMiddle(CGSize?)

    /// What the window is asked for
    enum Request: Sendable, Equatable {
        case topLeft(CGPoint)
        case floating(FloatingFrame)
        case frame(CGPoint, CGSize)
    }

    /// The last frame that MarSpace sent may still wait for the app of the window. A window that stays where it is stays where that one puts it
    var replacesTheFrameOnItsWay: Bool { self != .whereItIs }

    /// The monitor whose middle a window goes to is the one that it's on, the nearest one for a window in the corner of a workspace that isn't
    /// shown. A floating window that can't be seen goes there too (MarSpace crashed while it was in its corner, or its monitor is gone)
    ///
    /// - Parameter now: where the window is. nil if its app doesn't say it: the main monitor
    /// - Returns: nil if it stays as it is, or if there is no monitor
    func request(from now: Rect?, _ monitors: [MonitorRects]) -> Request? {
        let size: CGSize?
        switch self {
            case .whereItIs:
                guard let now, !Self.isSeen(now, monitors) else { return nil }
                size = now.size
            case .outOfTheCorner(let frame):
                if Self.isSeen(frame, monitors) { return .topLeft(frame.topLeftCorner) }
                size = frame.size
            case .given(let frame):
                if Self.isSeen(frame.rect, monitors) { return .floating(frame) }
                size = frame.rect.size
            case .inTheMiddle(let floatingSize): size = floatingSize
        }
        let nearest = now.flatMap { now in
            monitors.min { now.center.distance(toOuterFrame: $0.rect) < now.center.distance(toOuterFrame: $1.rect) }
        }
        guard let visible = (nearest ?? monitors.first(where: \.isMain) ?? monitors.first)?.visibleRect else { return nil }
        let result = size ?? visible.size
        return .frame(
            CGPoint(x: visible.minX + max(0, (visible.width - result.width) / 2), y: visible.minY + max(0, (visible.height - result.height) / 2)),
            result,
        )
    }

    /// More of it than the line that is seen of a window in a corner
    private static func isSeen(_ frame: Rect, _ monitors: [MonitorRects]) -> Bool {
        monitors.contains { monitor in
            guard let seen = frame.intersection(monitor.visibleRect) else { return false }
            return seen.width > Window.lineInTheCorner && seen.height > Window.lineInTheCorner
        }
    }
}

struct MonitorRects: Sendable {
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool
}

/// MarSpace quits, also because something went wrong (e.g. some windows are unbound): nothing in here may need a parent
/// - Returns: done when every app has answered
@MainActor
func leaveOnTheScreen(_ windows: [Window]) -> DispatchGroup {
    let monitors = globalUnsortedMonitorInfos.map { MonitorRects(rect: $0.rect, visibleRect: $0.visibleRect, isMain: $0.isMain) }
    let done = DispatchGroup()
    for window in windows {
        if let place = window.placeAtQuit { window.sendPlaceAtQuit(place, monitors, done) }
    }
    return done
}

extension Window {
    /// nil: it stays where it is, a popup that doesn't wait in the corner. Its place is its app's: a widget on the desktop is one of Notification Center
    @MainActor
    var placeAtQuit: PlaceAtQuit? {
        if parent is MacosPopupWindowsContainer, !isHiddenInCorner { return nil }
        guard isOneOfTheFloatingWindows else { return .inTheMiddle(lastFloatingSize) }
        if let floatingFrameToApply { return .given(floatingFrameToApply) }
        return isHiddenInCorner ? floatingFrameWhenShown.map(PlaceAtQuit.outOfTheCorner) ?? .inTheMiddle(lastFloatingSize) : .whereItIs
    }

    /// It floats, or does again when it leaves a macOS state: minimized, in macOS fullscreen, or its app is hidden
    var isOneOfTheFloatingWindows: Bool {
        switch parent {
            case is FloatingWindowsContainer: true
            case is TilingContainer: false // Bound there while it was in a macOS state: `layoutReason` is of that state until the next session
            default: layoutReason == .macos(prevParentKind: .floatingWindowsContainer)
        }
    }
}

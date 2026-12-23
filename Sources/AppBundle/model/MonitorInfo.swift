import AppKit
import Common
import Synchronization

private struct MonitorInfoImpl {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool
}

extension MonitorInfoImpl: MonitorInfo {
    var height: CGFloat { rect.height }
    var width: CGFloat { rect.width }
}

/// Use it instead of NSScreen because it can be mocked in tests
protocol MonitorInfo: AeroAny {
    /// The index in NSScreen.screens array. 1-based index
    var monitorAppKitNsScreenScreensId: Int { get }
    var name: String { get }
    var rect: Rect { get }
    var visibleRect: Rect { get }
    var width: CGFloat { get }
    var height: CGFloat { get }
    var isMain: Bool { get }
}

/// Which monitor it is: where the top left corner of its screen is. It tells two equal displays apart, which have the same name and
/// size. Another arrangement of the displays gives a monitor another position (see `gcMonitors`)
struct MonitorPosition: Hashable {
    static let ofMainMonitor = MonitorPosition(topLeftCorner: .zero)

    let topLeftCorner: CGPoint

    /// nil: there is no screen anymore at this position
    var monitorInfo: MonitorInfo? { globalUnsortedMonitorInfos.first { $0.position == self } }

    func distance(to other: MonitorPosition) -> CGFloat { (topLeftCorner - other.topLeftCorner).vectorLength }
}

extension MonitorInfo {
    var position: MonitorPosition { MonitorPosition(topLeftCorner: rect.topLeftCorner) }
}

final class LazyMonitorInfo: MonitorInfo {
    private let screen: NSScreen
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let width: CGFloat
    let height: CGFloat
    let isMain: Bool
    private var _rect: Rect?
    private var _visibleRect: Rect?

    init(monitorAppKitNsScreenScreensId: Int, isMain: Bool, _ screen: NSScreen) {
        self.monitorAppKitNsScreenScreensId = monitorAppKitNsScreenScreensId
        self.name = screen.localizedName
        self.width = screen.frame.width // Don't call rect because it would cause recursion during mainMonitor init
        self.height = screen.frame.height // Don't call rect because it would cause recursion during mainMonitor init
        self.screen = screen
        self.isMain = isMain
    }

    var rect: Rect {
        _rect ?? screen.rect.also { _rect = $0 }
    }

    var visibleRect: Rect {
        _visibleRect ?? screen.visibleRect.also { _visibleRect = $0 }
    }
}

// Note to myself: Don't use NSScreen.main, it's garbage
// 1. The name is misleading, it's supposed to be called "focusedScreen"
// 2. It's inaccurate because NSScreen.main doesn't work correctly from NSWorkspace.didActivateApplicationNotification &
//    kAXFocusedWindowChangedNotification callbacks.
extension NSScreen {
    fileprivate func toMonitorInfo(monitorAppKitNsScreenScreensId: Int) -> MonitorInfo {
        MonitorInfoImpl(
            monitorAppKitNsScreenScreensId: monitorAppKitNsScreenScreensId,
            name: localizedName,
            rect: rect,
            visibleRect: visibleRect,
            isMain: isMainScreen,
        )
    }

    fileprivate var isMainScreen: Bool {
        frame.minX == 0 && frame.minY == 0
    }

    /// The property is a replacement for Apple's crazy ``frame``
    ///
    /// - For ``MacWindow.topLeftCorner``, (0, 0) is main screen top left corner, and positive y-axis goes down.
    /// - For ``frame``, (0, 0) is main screen bottom left corner, and positive y-axis goes up (which is crazy).
    ///
    /// The property "normalizes" ``frame``
    fileprivate var rect: Rect { frame.withYAxisFlipped }

    /// Same as ``rect`` but for ``visibleFrame``
    fileprivate var visibleRect: Rect { visibleFrame.withYAxisFlipped }
}

/// The monitors of the unit tests: one, unless a test changed them (see `setTestMonitors(_:)`). Never empty
private let testMonitorRects = Mutex(defaultTestMonitorRects)
private let defaultTestMonitorRects = [Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)]
private var testMonitorInfos: [MonitorInfoImpl] {
    testMonitorRects.withLock { $0 }.enumerated().map { index, rect in
        MonitorInfoImpl(monitorAppKitNsScreenScreensId: index + 1, name: "Test Monitor \(index + 1)", rect: rect, visibleRect: rect, isMain: index == 0)
    }
}
/// Also of MarSpace itself, when macOS lists no screen (see ``mainMonitorInfo``): there is always one
private var testMonitorInfo: MonitorInfoImpl { testMonitorInfos.first.orDie() }

/// The screens of the unit tests change: e.g. the external display took the place of the built-in one, or came beside it.
/// The monitors follow when a session refreshes them (`gcMonitors`)
/// - Parameter rects: the first one is the main monitor, at (0, 0)
func setTestMonitors(_ rects: [Rect]) {
    check(rects.first?.topLeftCorner == .zero)
    testMonitorRects.withLock { $0 = rects }
}

/// Side by side, from the left to the right
func setTestMonitorSizes(_ sizes: [CGSize]) {
    setTestMonitors(sizes.reduce(into: []) { rects, size in
        rects.append(Rect(topLeftX: rects.last?.maxX ?? 0, topLeftY: 0, width: size.width, height: size.height))
    })
}

func setTestMonitorSize(_ size: CGSize) { setTestMonitorSizes([size]) }

/// The one screen that a test begins with
func resetTestMonitors() { testMonitorRects.withLock { $0 = defaultTestMonitorRects } }

var mainMonitorInfo: MonitorInfo {
    if isUnitTest { return testMonitorInfo }
    let screens = NSScreen.screens
    // Fallback: If main screen can't be found (e.g., during display reconfiguration),
    // return screens.first or testMonitor to avoid crash
    let screen = screens.withIndex.singleOrNil(where: \.value.isMainScreen) ?? screens.first.map { (0, $0) }
    guard let screen else { return testMonitorInfo }
    return LazyMonitorInfo(monitorAppKitNsScreenScreensId: screen.index + 1, isMain: true, screen.value)
}

var globalUnsortedMonitorInfos: [MonitorInfo] {
    isUnitTest
        ? testMonitorInfos
        : NSScreen.screens.enumerated().map { $0.element.toMonitorInfo(monitorAppKitNsScreenScreensId: $0.offset + 1) }
}

var globalSortedMonitorInfos: [MonitorInfo] {
    globalUnsortedMonitorInfos.sortedBy([\.rect.minX, \.rect.minY])
}

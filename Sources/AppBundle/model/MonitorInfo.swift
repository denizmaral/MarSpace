import AppKit
import Common
import Synchronization

private struct MonitorInfoImpl {
    let monitorAppKitNsScreenScreensId: Int
    let cgDisplayId: CGDirectDisplayID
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
    /// Of the display, as long as it's connected (see ``DisplayId``)
    var cgDisplayId: CGDirectDisplayID { get }
    var name: String { get }
    var rect: Rect { get }
    var visibleRect: Rect { get }
    var width: CGFloat { get }
    var height: CGFloat { get }
    var isMain: Bool { get }
}

/// Which display it is, also after it was unplugged and plugged in again, and wherever its screen is then
enum DisplayId: Hashable {
    case uuid(String)
    /// Without a UUID of its own (another screen may have the same one): known as long as it's connected. `MonitorNodes` numbers the connections, and a
    /// number never comes back: macOS gives its id of a display to another one, so nobody could tell them apart by that
    case connection(Int)

    /// It's the same display when it's connected again
    var isLasting: Bool {
        switch self {
            case .uuid: true
            case .connection: false
        }
    }

    /// Asks the window server. For the nodes, when the screens change (see ``MonitorNodes``)
    /// - Returns: nil if the display has no UUID
    init?(uuidOf cgDisplayId: CGDirectDisplayID) {
        if cgDisplayId == kCGNullDirectDisplay { // No display. macOS has a UUID for that too
            return nil
        } else if isUnitTest { // A test asks nothing of the Mac that it runs on
            self = .uuid("test display \(cgDisplayId)")
        } else if let uuid = unsafe CGDisplayCreateUUIDFromDisplayID(cgDisplayId)?.takeRetainedValue(), let string = CFUUIDCreateString(nil, uuid) {
            self = .uuid(string as String)
        } else {
            return nil
        }
    }
}

/// Which of the connected monitors it is: where the top left corner of its screen is. It tells two equal displays apart, which have the same
/// name and size. It's an address within one arrangement of the displays: another one gives a monitor another position, and the position
/// to another monitor. Across arrangements, the ``DisplayId`` tells which one it is (see ``MonitorNodes``)
struct MonitorPosition: Hashable {
    static let ofMainMonitor = MonitorPosition(topLeftCorner: .zero)

    let topLeftCorner: CGPoint

    func distance(to other: MonitorPosition) -> CGFloat { (topLeftCorner - other.topLeftCorner).vectorLength }
}

extension MonitorInfo {
    var position: MonitorPosition { MonitorPosition(topLeftCorner: rect.topLeftCorner) }
}

final class LazyMonitorInfo: MonitorInfo {
    private let screen: NSScreen
    let monitorAppKitNsScreenScreensId: Int
    let cgDisplayId: CGDirectDisplayID
    let name: String
    let width: CGFloat
    let height: CGFloat
    let isMain: Bool
    private var _rect: Rect?
    private var _visibleRect: Rect?

    init(monitorAppKitNsScreenScreensId: Int, isMain: Bool, _ screen: NSScreen) {
        self.monitorAppKitNsScreenScreensId = monitorAppKitNsScreenScreensId
        self.cgDisplayId = screen.cgDisplayId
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
            cgDisplayId: cgDisplayId,
            name: localizedName,
            rect: rect,
            visibleRect: visibleRect,
            isMain: isMainScreen,
        )
    }

    fileprivate var cgDisplayId: CGDirectDisplayID { cgDirectDisplayID ?? kCGNullDirectDisplay }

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
private let testScreens = Mutex(defaultTestScreens)
private typealias TestScreen = (display: CGDirectDisplayID, name: String?, rect: Rect)
private let defaultTestScreens: [TestScreen] = [(1, nil, Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080))]
private var testMonitorInfos: [MonitorInfoImpl] {
    testScreens.withLock { $0 }.enumerated().map { index, screen in
        MonitorInfoImpl(
            monitorAppKitNsScreenScreensId: index + 1, cgDisplayId: screen.display, name: screen.name ?? "Test Monitor \(screen.display)",
            rect: screen.rect, visibleRect: screen.rect, isMain: index == 0,
        )
    }
}
/// Also of MarSpace itself, when macOS lists no screen (see ``mainMonitorInfo``): there is always one
private var testMonitorInfo: MonitorInfoImpl { testMonitorInfos.first.orDie() }

/// The screens of the unit tests change: e.g. the external display took the place of the built-in one, or came beside it.
/// The monitors follow when a session refreshes them (`gcMonitors`)
/// - Parameter rects: the first one is the main monitor, at (0, 0)
/// - Parameter displays: which display each of them is. nil: 1, 2, ...
/// - Parameter names: what macOS calls them. nil: none that a test is about
func setTestMonitors(_ rects: [Rect], displays: [CGDirectDisplayID]? = nil, names: [String]? = nil) {
    check(rects.first?.topLeftCorner == .zero)
    let displays = displays ?? rects.indices.map { CGDirectDisplayID($0 + 1) }
    check(displays.count == rects.count && names.map { $0.count == rects.count } != false)
    testScreens.withLock { $0 = rects.indices.map { (displays[$0], names?[$0], rects[$0]) } }
}

/// Side by side, from the left to the right
func setTestMonitorSizes(_ sizes: [CGSize]) {
    setTestMonitors(sizes.reduce(into: []) { rects, size in
        rects.append(Rect(topLeftX: rects.last?.maxX ?? 0, topLeftY: 0, width: size.width, height: size.height))
    })
}

func setTestMonitorSize(_ size: CGSize) { setTestMonitorSizes([size]) }

/// The one screen that a test begins with
func resetTestMonitors() { testScreens.withLock { $0 = defaultTestScreens } }

var mainMonitorInfo: MonitorInfo {
    if isUnitTest { return testMonitorInfo }
    let screens = NSScreen.screens
    // Not the fallback of `[MonitorInfo].main`, which is the leftmost one: the rects of the screens are computed from the main one, which is asked for here.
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

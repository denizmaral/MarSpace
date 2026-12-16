import AppKit
import Common

/// What the app under the mouse uses a sideways swipe for at `location` (top left origin), if anything: it keeps the swipes
/// there, everywhere else they move the columns.
///
/// Asks the app under the mouse: not on the main thread, and not where events wait for the answer.
/// - Returns: nil also if the app doesn't tell (there is no element, a read fails): only an app that shows that it uses the
///   swipes keeps them
@concurrent
nonisolated func sidewaysSwipeUse(at location: CGPoint) async -> SidewaysSwipeUse? {
    let start = ContinuousClock.now
    let cost = SessionAxCost("sideways swipe") // Its calls and its duration are a line of the perf log
    defer { cost.sessionDidFinish() }
    let use = AxStats.$session.withValue(cost) { AXUIElement.at(location)?.sidewaysSwipeUse }
    let duration = ContinuousClock.now - start
    let answer = use?.rawValue ?? "nothing"
    perfLogger.debug("what uses a sideways swipe at the mouse: \(answer, privacy: .public)")
    if duration > slowSidewaysSwipeAnswer {
        perfLogger.error("slow answer to what uses a sideways swipe: ms=\(duration.milliseconds) axReads=\(cost.counters.reads) use=\(answer, privacy: .public)")
    }
    return use
}

/// The events of a gesture wait for the answer: from about a tenth of a second on, the columns (or the list) follow the
/// fingers visibly late. An answer takes a few milliseconds, a slower app is busy. Measured on macOS 27.2: 0 to 3 ms (4 to
/// 24 reads) for 18 swipes of the owner over Firefox (a web app, the tab bar) and other windows, and the walk alone 0.2 to
/// 0.6 ms on average from the elements of Finder, Mail, Firefox, Terminal and Calendar
private let slowSidewaysSwipeAnswer: Duration = .milliseconds(100)

/// What an app uses a sideways swipe for at a place. There is no attribute for it: these are what the accessibility API
/// shows of it. A view that takes the swipes without showing it (the weeks of Calendar) doesn't keep them
enum SidewaysSwipeUse: String, Sendable, Equatable {
    /// A list row with actions for it, e.g. "Delete" in Mail. AppKit offers the swipe actions of a row (`NSTableView`) as
    /// custom actions of its accessibility element: VoiceOver can't swipe. Seen on macOS 27.2: the rows of the mails in Mail
    /// offer "Name:Löschen\nTarget:0x0\nSelector:(null)", like the rows of a plain table with
    /// `tableView(_:rowActionsForRow:edge:)`. The sidebar of Mail has no swipe actions, its rows offer only
    /// "AXShowDefaultUI" and "AXShowAlternateUI". A row with custom actions of another kind keeps its swipes too
    case rowActions
    /// Content wider than its scroll area, e.g. the list view of Finder in a narrow window: the area has a horizontal
    /// scroll bar that is enabled. Seen in AppKit on macOS 27.2: a scroll view whose content fits has none, or a disabled
    /// one if it doesn't hide its scroll bars (`autohidesScrollers` off)
    case sidewaysScrolling
    /// A web page or a web app: its scripts get the scroll events and don't tell which ones they use (a 3D view orbits, a
    /// map pans), and a browser goes back and forward with the swipes. Seen on macOS 27.2: the 3D view of a web app in
    /// Firefox is a group in the web area without scroll bars, and the scroll area of the page tells no scroll bars at all.
    /// Electron apps are web apps too, where they show their content to the accessibility API
    case webContent
}

// Not with the helpers for the accessibility API (util/accessibility.swift): what an element tells about swipes is knowledge
// about these gestures
extension AxUiElementMock {
    /// The use of a sideways swipe at the element: the first one on the way up to its window
    var sidewaysSwipeUse: SidewaysSwipeUse? {
        var element: any AxUiElementMock = self
        for _ in 0 ..< 100 { // Web pages nest deep, the walk ends at the window. Not forever, whatever the app reports
            // One round trip each: an element without a scroll bar answers that in the same batch
            let (role, parent, horizontalScrollBar) = element.getAll(Ax.roleAttr, Ax.parentAttr, Ax.horizontalScrollBarAttr)
            switch role {
                case kAXRowRole where element.actionNames().contains(where: { !$0.hasPrefix(Ax.standardActionPrefix) }):
                    return .rowActions
                // A row without swipe actions goes on: its list may scroll sideways
                case kAXScrollAreaRole where horizontalScrollBar?.isEnabledScrollBar == true: return .sidewaysScrolling
                case Ax.webAreaRole: return .webContent
                case kAXWindowRole, kAXApplicationRole: return nil
                default: break
            }
            guard let parent else { return nil }
            element = parent
        }
        return nil
    }

    /// The scroll bar can scroll: it's disabled where the content fits (see `SidewaysSwipeUse.sidewaysScrolling`). One that
    /// doesn't tell can
    private var isEnabledScrollBar: Bool { self.get(Ax.enabledAttr) != false }
}

import AppKit
import Common

/// The element at `location` (top left origin) is in a list row with actions for a sideways swipe, e.g. "Delete" in Mail. The
/// list uses the swipes over it.
///
/// Asks the app under the mouse: not on the main thread, and not where events wait for the answer
@concurrent
nonisolated func hasSwipeActions(at location: CGPoint) async -> Bool {
    let start = ContinuousClock.now
    let result = AXUIElement.at(location)?.isInRowWithSwipeActions == true
    perfLogger.debug("swipe actions under the mouse: \(result) ms=\((ContinuousClock.now - start).milliseconds)")
    return result
}

extension AxUiElementMock {
    /// AppKit offers the swipe actions of a row (`NSTableView`) as custom actions of its accessibility element: VoiceOver
    /// can't swipe. Seen on macOS 27.2: the rows of the mails in Mail offer "Name:Löschen\nTarget:0x0\nSelector:(null)", like
    /// the rows of a plain table with `tableView(_:rowActionsForRow:edge:)`. The sidebar of Mail has no swipe actions, its
    /// rows offer only "AXShowDefaultUI" and "AXShowAlternateUI". There is no attribute for swipe actions: a row with
    /// custom actions of another kind keeps its swipes too
    var isInRowWithSwipeActions: Bool {
        var element: any AxUiElementMock = self
        for _ in 0 ..< 100 { // Web pages nest deep, the walk ends at the window. Not forever, whatever the app reports
            let (role, parent) = element.getAll(Ax.roleAttr, Ax.parentAttr)
            switch role {
                case kAXRowRole: return element.actionNames().contains { !$0.hasPrefix(Ax.standardActionPrefix) }
                case kAXWindowRole, kAXApplicationRole: return false
                default: break
            }
            guard let parent else { return false }
            element = parent
        }
        return false
    }
}

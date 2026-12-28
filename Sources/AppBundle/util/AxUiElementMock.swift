import AppKit
import Common

/// Alternative name: AttrAddressibleStorage
///
/// An element answers the three questions. Who wants to know something reads it (`read(_:)`, `get(_:)`, …): only there an answer that isn't one is counted
protocol AxUiElementMock {
    func ask<Attr: ReadableAttr>(_ attr: Attr) -> AxAnswer<Attr.T>
    /// Several attributes at once: one round trip to the app for an `AXUIElement` (see `AxStats`). Each one is nil if the element doesn't have it
    func askAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> AxAnswer<(First.T?, repeat (each Rest).T?)>
    func askWindowId() -> AxAnswer<CGWindowID>
    /// The actions that the element offers: the ones of the accessibility API (see `Ax.standardActionPrefix`), and custom ones
    func actionNames() -> [String]
}

extension AxUiElementMock {
    func read<Attr: ReadableAttr>(_ attr: Attr) -> AxAnswer<Attr.T> { NoAnswers.note(ask(attr), to: attr.key) }

    /// nil: also if there was no answer
    func get<Attr: ReadableAttr>(_ attr: Attr) -> Attr.T? { read(attr).value }

    func readAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> AxAnswer<(First.T?, repeat (each Rest).T?)> {
        NoAnswers.note(askAll(first, repeat each rest), to: "\(first.key) and what is asked with it")
    }

    /// See ``askAll(_:_:)``. All nil: also if there was no answer
    func getAll<First: ReadableAttr, each Rest: ReadableAttr>(_ first: First, _ rest: repeat each Rest) -> (First.T?, repeat (each Rest).T?) {
        readAll(first, repeat each rest).value ?? (nil, repeat Optional<(each Rest).T>.none)
    }

    /// nil: also if there was no answer
    func containingNativeWindowId() -> CGWindowID? { readWindowId().value }
    private func readWindowId() -> AxAnswer<CGWindowID> { NoAnswers.note(askWindowId(), to: "the id of a window") }

    /// The element was a window: whether it still is one, as far as is known. A busy app hasn't closed it
    var isStillAWindow: Bool {
        switch readWindowId() {
            case .value, .noAnswer: true
            case .noValue, .gone: false
        }
    }

    var cast: AXUIElement { self as! AXUIElement }

    /// The window that the sheet is attached to (also a sheet over a sheet). nil: the element isn't a sheet, or it
    /// doesn't tell its window.
    ///
    /// A sheet (a file picker, "Do you want to keep the changes?") is a window of its own for the window server, and its app
    /// reports it as its focused window while it's open. But it's a part of the window that it's attached to: it moves
    /// with it, and the app doesn't list it among its windows. The focused window and the window under the mouse are the
    /// window with the sheet. Taken for itself, the sheet is a window that MarSpace doesn't manage: an app that was
    /// activated while its sheet was open (the Dock, cmd-tab, a notification) didn't get the focus of MarSpace, its
    /// window stayed in the corner of the screen with the workspace that wasn't shown
    var windowOfSheet: WindowIdAndAxUiElementMock? {
        guard get(Ax.roleAttr) == kAXSheetRole else { return nil }
        var element: any AxUiElementMock = self
        for _ in 0 ..< 8 { // No app nests sheets that deep. Not forever, whatever the app reports
            guard let parent = element.get(Ax.parentAttr), let role = parent.get(Ax.roleAttr) else { return nil }
            if role == kAXWindowRole { return parent.containingNativeWindowId().map { ($0, parent) } }
            guard role == kAXSheetRole else { return nil }
            element = parent
        }
        return nil
    }

    /// The element is a window. One round trip to its app, one for each of its children up to the tab bar, and one for the tabs in it. Without an answer to one of
    /// them nothing is known: a child that doesn't say what it is can be the tab bar
    var tabBar: NativeWindows.TabBar {
        switch NoAnswers.none(in: { askedTabBar }) {
            case .success(let tabBar): tabBar
            case .failure: NativeWindows.TabBar(tabsCount: nil, isInMacosFullscreen: nil)
        }
    }

    private var askedTabBar: NativeWindows.TabBar {
        let (children, isInMacosFullscreen) = getAll(Ax.childrenAttr, Ax.isFullscreenAttr)
        let tabsCount: Int? = if let children {
            if let tabBar = children.first(where: { $0.get(Ax.roleAttr) == kAXTabGroupRole }) { tabBar.get(Ax.tabsCountAttr) } else { 0 }
        } else {
            nil
        }
        return NativeWindows.TabBar(tabsCount: tabsCount, isInMacosFullscreen: isInMacosFullscreen)
    }

    /// The focused window of the app (the element is the app): the focus in a sheet is the focus of the window that the
    /// sheet is attached to. A sheet that doesn't tell its window stays the focused window, as before
    var focusedWindowOfApp: WindowIdAndAxUiElementMock? {
        self.get(Ax.focusedWindowAttr).map { $0.ax.windowOfSheet ?? $0 }
    }
}

import Common
import Darwin

/// The focus of macOS as the sessions know it, and what MarSpace asked macOS for: macOS does it later, maybe after the next session
struct MacosFocus {
    /// macOS brings another app to the front within this time, when it was told to or when the app in front quit. Counted from then: an app
    /// that hangs before macOS is told isn't part of it, but the time until a session sees the app in front is. Measured on macOS 27.2 on 2026-12-24 and
    /// 25: 414 times, the median is 20 ms, 95 % are within 42 ms, and the longest took 508 ms
    static let longestHandover: Duration = .seconds(1)

    /// The focused window of macOS that the last session saw. nil: there was none to follow, whichever app is in front
    fileprivate(set) var window: OpaqueWindowId? = nil
    /// What macOS brings to the front because of MarSpace: until a session sees the app there, or the request is withdrawn
    private var requests: [Request] = []
    private var takeover: Takeover? = nil

    private struct Request {
        /// nil: whichever has the focus of the app
        let window: OpaqueWindowId?
        let pid: pid_t
        let askedAt: ContinuousClock.Instant
        /// macOS knows it. nil: the app is raising the window first
        var toldAt: ContinuousClock.Instant? = nil

        /// One that macOS doesn't know yet has the same limit: its window may be gone, and then nobody tells macOS. After it, the window is asked for
        /// again
        func isPending(_ now: ContinuousClock.Instant) -> Bool { now - (toldAt ?? askedAt) <= MacosFocus.longestHandover }
    }

    private struct Takeover {
        let window: OpaqueWindowId
        let since: ContinuousClock.Instant
        var isRefused = false
    }

    /// The last one wins, but macOS still does what it was told before
    mutating func ask(for window: OpaqueWindowId, of pid: pid_t, now: ContinuousClock.Instant = .now) {
        withdraw()
        requests.append(Request(window: window, pid: pid, askedAt: now))
    }

    /// From now on it can't be withdrawn anymore
    /// - Parameter window: nil: macOS goes back to the app by itself, since a window of MarSpace closes
    mutating func macosIsTold(of window: OpaqueWindowId?, of pid: pid_t, now: ContinuousClock.Instant = .now) {
        withdraw()
        requests.removeAll { !$0.isPending(now) } // Never answered: the app was in front already, or macOS refused
        requests.append(Request(window: window, pid: pid, askedAt: now, toldAt: now))
    }

    /// What macOS doesn't know yet
    mutating func withdraw() { requests.removeAll { $0.toldAt == nil } }

    /// The app still raises the window, macOS isn't told yet
    func isRaising(_ window: OpaqueWindowId, now: ContinuousClock.Instant = .now) -> Bool {
        requests.contains { $0.window == window && $0.toldAt == nil && $0.isPending(now) }
    }

    /// Asked again, it would start over
    func isUnderWay(_ window: OpaqueWindowId, now: ContinuousClock.Instant = .now) -> Bool {
        requests.contains { $0.window == window && $0.isPending(now) }
    }

    /// A session sees the app in front
    /// - Returns: how long macOS took to bring it there for MarSpace. nil: MarSpace didn't ask for it, or so long ago that macOS didn't do it.
    ///   Then it's the choice of the user, and so is the next time
    mutating func handover(to pid: pid_t, now: ContinuousClock.Instant = .now) -> Duration? {
        defer { requests.removeAll { $0.pid == pid && $0.toldAt != nil } }
        return requests.last { $0.pid == pid && $0.toldAt != nil && $0.isPending(now) }?.toldAt.map { now - $0 }
    }

    enum TakeoverState { case asked, askedAgain, refused }

    /// MarSpace asks for the keyboard, which the window has. Every session does until macOS has done it
    /// - Returns: `.refused` once, when macOS had its time
    mutating func takeOver(from window: OpaqueWindowId, now: ContinuousClock.Instant = .now) -> TakeoverState {
        guard let takeover, takeover.window == window else {
            takeover = Takeover(window: window, since: now)
            return .asked
        }
        if takeover.isRefused || now - takeover.since <= Self.longestHandover { return .askedAgain }
        self.takeover?.isRefused = true
        return .refused
    }

    /// The keyboard isn't with that window anymore, or may stay there
    /// - Returns: how long ago MarSpace asked for it. nil: it didn't
    @discardableResult
    mutating func endTakeover(now: ContinuousClock.Instant = .now) -> Duration? {
        defer { takeover = nil }
        return takeover.map { now - $0.since }
    }
}

@MainActor var macosFocus = MacosFocus()

/// For the log: from which window to which, and the session that sees it
@MainActor func changeOfTheMacosFocus(to nativeFocused: Window?) -> String {
    "\(nativeFocused?.windowId.description ?? "nil") (was \(macosFocus.window?.description ?? "nil")), session \(AxStats.session?.work.description ?? "none")"
}

/// The data should flow (from nativeFocused to focused) and
///                      (from nativeFocused to MacosFocus.window)
/// Alternative names: takeFocusFromMacOs, syncFocusFromMacOs
@MainActor func updateFocusCache(_ nativeFocused: Window?) {
    if nativeFocused?.parent is MacosPopupWindowsContainer {
        return
    }
    let handover = nativeFocused.flatMap { macosFocus.handover(to: $0.app.pid) }
    if let handover { focusLogger.info("macOS brought the app of window \(nativeFocused?.windowId.description ?? "nil", privacy: .public) to the front: ms=\(handover.milliseconds, privacy: .public)") }
    if nativeFocused?.windowId != macosFocus.window {
        let change = changeOfTheMacosFocus(to: nativeFocused)
        if handover != nil, globalFocus.windowOrNil == nil {
            // MarSpace had asked for it, and the user went on to an empty workspace meanwhile. It would take them back
            focusLogger.notice("doesn't follow the macOS focus \(change, privacy: .public): it was asked for before the workspace was empty")
        } else {
            focusLogger.info("takes over the macOS focus \(change, privacy: .public)")
            // Not the window that MarSpace focused (its own focus arrives in macOS later): e.g. the window of an app that was
            // just launched, which its window rule may have moved to another workspace
            if let nativeFocused, nativeFocused != globalFocus.windowOrNil { countFocusChangeByMacOs() }
            _ = nativeFocused?.focusWindow()
        }
        macosFocus.window = nativeFocused?.windowId
    }
    (nativeFocused?.app as? MacApp)?.lastFocusedNativeWindowOpaqueId = nativeFocused?.windowId
}

import Common
import CoreGraphics

/// Who is asked about the native windows of an app: the app, through the accessibility API and on its thread, and the window server
protocol NativeWindowSource {
    /// A window as the app gives it
    associatedtype Element
    /// A window that MarSpace keeps, and whose notifications it gets
    associatedtype Kept

    /// Throws ``NoAnswer``: nothing is known. nil: no window has the focus
    func focused() throws -> (windowId: UInt32, ax: Element)?
    /// Throws ``NoAnswer``: nothing is known. Not an empty list: the app would have closed its windows
    func listed() throws -> [(windowId: UInt32, ax: Element)]
    /// Not asked for a listed window. true: also if there is no answer
    func exists(_ window: Kept) -> Bool
    func keep(_ window: Element) throws -> KeptNativeWindow<Kept>
    func frame(of window: Element) -> CGRect?
    func tabBar(of window: Element) -> NativeWindows.TabBar
    /// Of all windows, also of the ones that aren't on the screen
    func framesOfWindowServer() -> [UInt32: CGRect]
    /// Throws if the answers aren't needed anymore: the rest isn't asked
    func checkGoesOn() throws
}

enum KeptNativeWindow<Kept> {
    case kept(Kept)
    /// A new window while the mouse button is down
    case waitsForTheMouse
    /// The app doesn't send its notifications
    case refused
}

extension NativeWindows {
    /// What a window shows of its tabs. nil: the app didn't answer
    struct TabBar: Equatable {
        /// 0: there is no tab bar. Recorded with Terminal and Finder on the desktop. Not known: what they say in macOS fullscreen
        let tabsCount: Int?
        let isInMacosFullscreen: Bool?
    }

    /// A listed window that may have to do with the tabs of another one
    struct Look {
        /// It's at the corner of these windows, which aren't listed anymore, and as wide
        let inPlaceOf: Set<UInt32>
        let tabBar: TabBar
        /// See ``isBack(_:)``
        let isBack: Bool
    }

    /// What the app says of its windows, read in one job on its thread
    struct Reading {
        /// The kept ones that still exist, and the listed ones
        let existing: Set<UInt32>
        let listed: Set<UInt32>
        /// A listed window isn't among the existing ones for now: the mouse button is down
        let isWaitingForTheMouse: Bool
        let looks: [UInt32: Look]
        /// The windows that aren't listed anymore, and that the window server doesn't know anymore either. Only looked for if another one can be in their place
        let lostWithoutAFrame: Set<UInt32>
    }

    /// Looking at the windows took longer than usual. Measured on a busy Mac: 0.1 ms for the frame of a window, and up to 0.6 ms for its tab bar, but 100 to
    /// 105 ms in Mail and Calendar. Mostly one tab bar is looked for
    private static let slowLooking: Duration = .milliseconds(250)

    /// What the app lists, and which of the `kept` windows still exist
    /// - Parameter checkGoesOn: before every window that is asked
    static func list<Source: NativeWindowSource>(
        _ source: Source, _ kept: [UInt32: Source.Kept], checkGoesOn: () throws -> Void,
    ) throws -> (listed: [(windowId: UInt32, ax: Source.Element)], existing: [UInt32: Source.Kept]) {
        let listed = try source.listed()
        let existing = try kept.filterExisting(listed: Set(listed.map(\.windowId)), checkGoesOn: checkGoesOn, isWindow: source.exists)
        return (listed, existing)
    }

    /// - Parameter kept: gets the windows that the app opened meanwhile, and loses the ones that are gone. Unchanged if the app doesn't answer
    func read<Source: NativeWindowSource>(_ source: Source, _ kept: inout [UInt32: Source.Kept], isLocked: Bool) throws -> Reading {
        // Nobody asks a tab that isn't shown whether it still exists: that would be a call per tab in every session
        var windows = kept.filter { !isOnlyATab($0.key) }
        // Second line of defence against lock screen. See the first line of defence: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        let (listed, stillThere) = try Self.list(source, isLocked ? [:] : windows, checkGoesOn: source.checkGoesOn)
        if !isLocked { windows = stillThere }
        var isWaitingForTheMouse = false
        for (id, window) in listed where windows[id] == nil {
            try source.checkGoesOn()
            switch try source.keep(window) {
                case .kept(let new): windows[id] = new
                case .waitsForTheMouse: isWaitingForTheMouse = true
                case .refused: break
            }
        }
        kept = windows
        let existing = Set(windows.keys)
        let (looks, lostWithoutAFrame) = try look(source, listed.filter { existing.contains($0.windowId) }, existing: existing)
        return Reading(
            existing: existing, listed: Set(listed.map(\.windowId)), isWaitingForTheMouse: isWaitingForTheMouse,
            looks: looks, lostWithoutAFrame: lostWithoutAFrame,
        )
    }

    /// The window with the focus, and the windows of the app if that one can be a tab: read in the same job, they are of the same moment
    func readFocused<Source: NativeWindowSource>(
        _ source: Source, _ kept: inout [UInt32: Source.Kept], isLocked: Bool,
    ) throws -> (nativeId: UInt32, reading: Reading?)? {
        guard let (id, window) = try source.focused() else { return nil }
        let reading = isSettled(id) ? nil : try read(source, &kept, isLocked: isLocked)
        if kept[id] == nil {
            guard case .kept(let new) = try source.keep(window) else { return nil }
            kept[id] = new // An app doesn't list every window that can have the focus
        }
        return (id, reading)
    }

    /// Mostly no window was lost, and nobody is asked
    private func look<Source: NativeWindowSource>(
        _ source: Source, _ listed: [(windowId: UInt32, ax: Source.Element)], existing: Set<UInt32>,
    ) throws -> ([UInt32: Look], lostWithoutAFrame: Set<UInt32>) {
        let ids = Set(listed.map(\.windowId))
        let lost = lost(listed: ids)
        let candidates = listed.filter { candidate in lost.contains { canBeTabs(lost: $0, shown: candidate.windowId, existing: existing) } }
        let parts = split(listed: ids).filter { !$0.others.isEmpty }.reduce(into: Set()) { $0.formUnion($1.parts) }
        if candidates.isEmpty && parts.isEmpty { return ([:], []) }
        let start = ContinuousClock.now
        var looks: [UInt32: Look] = [:]
        for (id, window) in listed where parts.contains(id) {
            try source.checkGoesOn()
            looks[id] = Look(inPlaceOf: [], tabBar: source.tabBar(of: window), isBack: isBack(id))
        }
        let frames = candidates.isEmpty ? [:] : source.framesOfWindowServer()
        for (id, window) in candidates {
            try source.checkGoesOn()
            // As the app says it: the window server may not have the window yet
            guard let frame = source.frame(of: window) ?? frames[id] else { continue }
            let places = lost.filter { frames[$0]?.hasSameCornerAndWidth(as: frame) == true }
            if !places.isEmpty { looks[id] = Look(inPlaceOf: Set(places), tabBar: looks[id]?.tabBar ?? source.tabBar(of: window), isBack: isBack(id)) }
        }
        let duration = ContinuousClock.now - start
        let message = "looked for the tabs of \(lost.count) windows that aren't listed anymore: ms=\(duration.milliseconds) frames=\(candidates.count) tabBars=\(looks.count)"
        if duration > Self.slowLooking {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
        return (looks, Set(lost.filter { frames[$0] == nil }))
    }
}

extension NativeWindows.Reading {
    /// Why a tab wasn't recognized can't be found out later
    func logLooks() {
        for (id, look) in looks.sorted(by: { $0.key < $1.key }) {
            let place = look.inPlaceOf.isEmpty ? "beside another tab of its window" : "in the place of \(look.inPlaceOf.sorted())"
            let (tabs, fullscreen) = (look.tabBar.tabsCount.map(String.init) ?? "unknown", look.tabBar.isInMacosFullscreen.map(String.init) ?? "unknown")
            windowsLogger.notice("\(id) is \(place, privacy: .public): tabs=\(tabs, privacy: .public) fullscreen=\(fullscreen, privacy: .public) back=\(look.isBack)")
        }
    }
}

extension CGRect {
    /// The app and the window server say it a little differently while a window moves. Recorded: 860 and 861 for the same one
    private static let tolerance: CGFloat = 2

    /// The tabs of a group share them. Not the height, which changes with the tab bar. Recorded with Terminal on macOS 27.2: 1301x897 became 1301x939 with
    /// the second tab, and 1301x861 after the last tab but one was closed
    fileprivate func hasSameCornerAndWidth(as other: CGRect) -> Bool {
        abs(minX - other.minX) <= Self.tolerance && abs(minY - other.minY) <= Self.tolerance && abs(width - other.width) <= Self.tolerance
    }
}

import Common

/// The native windows of an app, and which window of MarSpace each of them is.
///
/// Every tab of a native tab group is a native window of its own, and the app lists only the one that is shown. For the user the group is one window: another
/// tab that is shown takes its place, with all that the window is (its tile, popped out, pinned, the focus). macOS doesn't say which windows are tabs of each
/// other. It's concluded when a window isn't listed anymore and another one is in its place (see ``Verdict``), and remembered from then on.
///
/// A wrong conclusion would stay: the user would lose a window. A tab that isn't recognized is only a window too many. So in doubt they are two windows, and
/// the doubt is remembered: it's decided when the two change places, but not in macOS fullscreen, where all windows are in the same place.
///
/// Two windows can't always be told from tabs: one that MarSpace has never seen, on a macOS Space that wasn't shown yet, is taken for a tab of the one that was
/// shown before if it has tabs and is in its place. Once both are listed they are two again
struct NativeWindows: Sendable {
    /// Never pruned: while the screen is locked, AX reports windows as gone, and closedWindowsCache matches
    /// the windows re-detected after unlock by their OpaqueWindowId
    // todo: start prunning after we get rid of closedWindowsCache
    private var ids = BiDictionary<OpaqueWindowId, UInt32>()
    /// The tabs of a window behind the one that is shown. Every tab is in one group. Only their ids, which macOS doesn't use twice: one that was closed stays
    /// here. Not pruned either
    private var tabsBehind: [OpaqueWindowId: Set<UInt32>] = [:]
    /// Two windows that may be tabs of one
    private var undecided: [Pair: Doubt] = [:]
    /// Of the last reading
    private var statuses: [UInt32: WindowLifeStatus] = [:]

    private struct Pair: Hashable {
        /// The one that stays if they are one: it has the place that the user gave it
        let older: OpaqueWindowId
        let younger: OpaqueWindowId

        init(_ one: OpaqueWindowId, _ other: OpaqueWindowId) { (older, younger) = one.rawId < other.rawId ? (one, other) : (other, one) }
    }

    private enum Doubt {
        /// The younger one appeared in the place of the older one, which may be a tab that is just closing
        case appeared(at: ContinuousClock.Instant)
        /// Both were there: the user may have merged them. Or one of them has to do with a window that was in doubt
        case known
    }

    /// A tab that is closed can still answer for a moment. Recorded: the window server has it for 60 to 90 ms. Plenty for a slow app, and too short for a user to
    /// go to another Space and close a window there
    private static let longestClosing: Duration = .seconds(1)

    /// Where MarSpace has a window
    enum Place {
        case onTheDesktop, inMacosFullscreen
        /// It has no tabs. E.g. the window that an app shows only while its window goes fullscreen, which took the id of that one
        case popup
    }

    /// Whether a window is another tab of the one that isn't listed anymore
    private enum Verdict {
        case tabs(TabEvidence)
        /// It has no tab bar. That of a new tab may come late
        case noTabBar
        /// Nothing speaks for the one or the other
        case unknown
        case twoWindows
    }

    enum TabEvidence: String {
        /// It was a tab of the window before
        case remembered
        /// The window has a tab bar, which a window without another tab mostly doesn't have
        case tabBar
        /// The one before doesn't exist anymore
        case closed
    }

    struct TabChange: Equatable {
        let window: OpaqueWindowId
        let shown: UInt32
        let evidence: TabEvidence
    }

    var count: Int { statuses.count }
    /// The life statuses of the windows that exist, as the last reading told them
    var windows: [OpaqueWindowId: WindowLifeStatus] {
        statuses.reduce(into: [:]) { result, status in result[ids.backward[status.key].orDie("Only windows have a status")] = status.value }
    }

    func nativeId(of window: OpaqueWindowId) -> UInt32? { ids.forward[window] }
    /// A tab behind the one that is shown is a part of its window. nil: it isn't known
    func window(of nativeId: UInt32) -> OpaqueWindowId? { ids.backward[nativeId] ?? tabsBehind.first { $0.value.contains(nativeId) }?.key }

    @MainActor mutating func register(_ nativeId: UInt32) -> OpaqueWindowId {
        if let known = window(of: nativeId) { return known }
        let window = OpaqueWindowId.nextUniqId()
        ids.put(window, nativeId)
        return window
    }

    private func isBehind(_ nativeId: UInt32) -> Bool { tabsBehind.values.contains { $0.contains(nativeId) } }

    /// The window that has it as a tab, shown or behind. nil: it isn't known
    private func group(of nativeId: UInt32) -> OpaqueWindowId? { tabsBehind.first { $0.value.contains(nativeId) }?.key ?? ids.backward[nativeId] }
    private func isAlive(_ window: OpaqueWindowId) -> Bool { ids.forward[window].map { statuses[$0] == .alive } ?? false }
    /// It's known, and its window wasn't listed until now: it comes back from another macOS Space
    func isBack(_ nativeId: UInt32) -> Bool { group(of: nativeId).map { !isAlive($0) } ?? false }

    private mutating func putInDoubt(_ one: OpaqueWindowId, _ other: OpaqueWindowId) {
        if one != other { undecided[Pair(one, other)] = undecided[Pair(one, other)] ?? .known }
    }

    /// Not about a listed one: that is another window than the listed ones
    private mutating func passDoubts(of window: OpaqueWindowId, to other: OpaqueWindowId, listed: Set<UInt32>) {
        for third in inDoubt(with: window) where ids.forward[third].map(listed.contains) != true { putInDoubt(other, third) }
    }

    private func inDoubt(with window: OpaqueWindowId) -> [OpaqueWindowId] {
        undecided.keys.compactMap { $0.older == window ? $0.younger : $0.younger == window ? $0.older : nil }
    }

    /// It never was a window of its own, or isn't one anymore
    func isOnlyATab(_ nativeId: UInt32) -> Bool { ids.backward[nativeId] == nil && isBehind(nativeId) }

    /// It's a window, whatever a reading says
    func isSettled(_ nativeId: UInt32) -> Bool {
        guard let window = ids.backward[nativeId], !isBehind(nativeId) else { return false }
        return statuses[nativeId] == .alive || inDoubt(with: window).isEmpty
    }

    func lost(listed: Set<UInt32>) -> [UInt32] { statuses.filter { $0.value == .alive && !listed.contains($0.key) }.map(\.key).sorted() }

    /// Whether anything could follow from a look at the window that is shown
    func canBeTabs(lost: UInt32, shown: UInt32, existing: Set<UInt32>) -> Bool {
        guard let window = ids.backward[lost] else { return false }
        guard let other = group(of: shown) else { return true } // A new one
        if other == window { return false } // Its tab, that is known
        // Two windows that were both listed: the user merged them. A closed one can't be behind another one
        return undecided[Pair(window, other)] != nil || isAlive(other) && existing.contains(lost)
    }

    /// - Parameter placeOf: nil: MarSpace doesn't have the window (anymore, or yet)
    /// - Returns: the windows that show another tab now
    @MainActor mutating func apply(_ reading: Reading, now: ContinuousClock.Instant = .now, placeOf: (OpaqueWindowId) -> Place?) -> [TabChange] {
        let listed = reading.listed.intersection(reading.existing)
        let groups = listed.filter(isBehind).reduce(into: [:]) { $0[$1] = group(of: $1) }
        splitGroups(listed: listed, reading)
        let changes = showRememberedTabs(listed: listed) + showNewTabs(listed: listed, reading, placeOf) + decideTheUndecided(listed: listed, reading, now, placeOf)
        for id in listed.sorted() {
            let isNew = window(of: id) == nil
            let window = register(id)
            // It was dragged out of a window: the other tabs may be of the one or the other
            if let group = groups[id], group != window { for other in inDoubt(with: group) { putInDoubt(window, other) } }
            if !isNew { continue }
            // It may be in the place of one that was closed, which nobody knows anymore: another tab of that one, or of what that one may have been a tab of
            for closed in reading.lostWithoutAFrame.compactMap({ ids.backward[$0] }) {
                if tabsBehind[closed] != nil { putInDoubt(window, closed) }
                for other in inDoubt(with: closed) { putInDoubt(window, other) }
            }
        }
        let before = statuses
        statuses = [:]
        for id in reading.existing.sorted() where !isOnlyATab(id) {
            statuses[id] = status(of: id, before: before, listed: listed, reading, now, placeOf)
        }
        return changes
    }

    /// The window that has the focus of the app. The tabs come first: a new tab that is registered as a new window gets a tile and the focus, and the window
    /// rules run for it
    @MainActor mutating func focused(
        _ focused: (nativeId: UInt32, reading: Reading?), placeOf: (OpaqueWindowId) -> Place?,
    ) -> (window: OpaqueWindowId, changes: [TabChange]) {
        let changes = focused.reading.map { apply($0, placeOf: placeOf) } ?? []
        return (register(focused.nativeId), changes)
    }

    /// Two tabs of a group are listed: one of them was dragged out, and is a window of its own now
    func split(listed: Set<UInt32>) -> [(window: OpaqueWindowId, parts: Set<UInt32>, others: Set<UInt32>)] {
        tabsBehind.sorted { $0.key.rawId < $1.key.rawId }.compactMap { window, tabs in
            guard let shown = ids.forward[window], listed.contains(shown), !tabs.isDisjoint(with: listed) else { return nil }
            return (window, tabs.intersection(listed).union([shown]), tabs.subtracting(listed))
        }
    }

    /// The other tabs are behind the one that has a tab bar
    @MainActor private mutating func splitGroups(listed: Set<UInt32>, _ reading: Reading) {
        for (window, parts, others) in split(listed: listed) {
            tabsBehind[window] = nil
            if others.isEmpty { continue }
            let withATabBar = parts.filter { reading.looks[$0]?.tabBar.tabsCount ?? 0 >= 2 }
            if let part = withATabBar.first, withATabBar.count == 1 {
                tabsBehind[register(part), default: []].formUnion(others)
            } else {
                // Nobody says whose they are. They are recognized again when they are shown
                for tab in others { ids.backward[tab].map { ids.remove($0) } }
            }
        }
    }

    /// Wherever they are, and however many windows changed
    private mutating func showRememberedTabs(listed: Set<UInt32>) -> [TabChange] {
        var changes: [TabChange] = []
        for (window, tabs) in tabsBehind.sorted(by: { $0.key.rawId < $1.key.rawId }) {
            guard let shown = tabs.intersection(listed).min() else { continue }
            tabsBehind[window]?.subtract(listed)
            changes.append(show(shown, in: window, .remembered))
        }
        return changes
    }

    private mutating func showNewTabs(listed: Set<UInt32>, _ reading: Reading, _ placeOf: (OpaqueWindowId) -> Place?) -> [TabChange] {
        var changes: [TabChange] = []
        let lost = lost(listed: listed)
        for gone in lost {
            guard let window = ids.backward[gone], placeOf(window) != .popup else { continue }
            let new = listed.filter { ids.backward[$0] == nil }.sorted()
            for shown in new {
                switch verdict(gone, shown, reading, placeOf) {
                    case .tabs(let evidence): changes.append(show(shown, in: window, evidence))
                    // The window server forgot the closed one already, there is nothing to compare. An unrelated window that opened in the same moment gets its place
                    case .twoWindows where lost.count == 1 && new.count == 1 && reading.lostWithoutAFrame.contains(gone) && !reading.existing.contains(gone):
                        changes.append(show(shown, in: window, .closed))
                    case .noTabBar, .unknown, .twoWindows: continue
                }
                break
            }
        }
        return changes
    }

    private mutating func decideTheUndecided(
        listed: Set<UInt32>, _ reading: Reading, _ now: ContinuousClock.Instant, _ placeOf: (OpaqueWindowId) -> Place?,
    ) -> [TabChange] {
        var changes: [TabChange] = []
        for pair in undecided.keys.sorted(by: { ($0.older.rawId, $0.younger.rawId) < ($1.older.rawId, $1.younger.rawId) }) {
            guard let doubt = undecided[pair], let older = ids.forward[pair.older], let younger = ids.forward[pair.younger] else { continue } // Decided just now
            let isYoungerShown = listed.contains(younger)
            let (gone, shown) = isYoungerShown ? (older, younger) : (younger, older)
            let (goneWindow, shownWindow) = isYoungerShown ? (pair.older, pair.younger) : (pair.younger, pair.older)
            if !listed.contains(shown) { continue }
            let verdict: Verdict = if listed.contains(gone) {
                .twoWindows
            } else if placeOf(pair.older) == .popup || placeOf(pair.younger) == .popup {
                .twoWindows
            } else if !reading.existing.contains(gone) {
                if case .appeared(let at) = doubt, isYoungerShown, now - at <= Self.longestClosing {
                    .tabs(.closed)
                } else {
                    tabsBehind[goneWindow] == nil ? .twoWindows : .unknown // Its other tabs may still be there
                }
            } else if statuses[gone] == .alive { // They changed places
                verdict(gone, shown, reading, placeOf)
            } else {
                .unknown
            }
            switch verdict {
                case .tabs(let evidence):
                    // The older one may be closed, and one of its other tabs is shown now
                    let (stays, goes) = placeOf(pair.older) == nil && placeOf(pair.younger) != nil ? (pair.younger, pair.older) : (pair.older, pair.younger)
                    changes.append(show(shown, in: stays, evidence, mergedWith: goes))
                case .noTabBar, .twoWindows:
                    undecided[pair] = nil
                    // A third one that may be a tab of the one may be a tab of the other
                    if listed.contains(gone) || !reading.existing.contains(gone) { passDoubts(of: goneWindow, to: shownWindow, listed: listed) }
                    if listed.contains(gone) { passDoubts(of: shownWindow, to: goneWindow, listed: listed) }
                case .unknown: break
            }
        }
        return changes
    }

    private mutating func show(_ shown: UInt32, in window: OpaqueWindowId, _ evidence: TabEvidence, mergedWith absorbed: OpaqueWindowId? = nil) -> TabChange {
        var tabs: Set<UInt32> = []
        for merged in [window, absorbed].compactMap(\.self) {
            tabs.formUnion(tabsBehind.removeValue(forKey: merged) ?? [])
            if let tab = ids.forward[merged] {
                tabs.insert(tab)
                statuses[tab] = nil
            }
        }
        // The tab may have been a window of its own, which the user merged into this one: that window is gone now
        for gone in [absorbed, ids.backward[shown]].compactMap(\.self) where gone != window {
            ids.remove(gone)
            // What may be a tab of the window that is gone may be one of the window that has its tabs now
            for other in inDoubt(with: gone) {
                undecided[Pair(gone, other)] = nil
                putInDoubt(window, other)
            }
        }
        ids.put(window, shown)
        tabsBehind[window] = tabs.subtracting([shown])
        statuses[shown] = .alive
        return TabChange(window: window, shown: shown, evidence: evidence)
    }

    private mutating func status(
        of id: UInt32, before: [UInt32: WindowLifeStatus], listed: Set<UInt32>, _ reading: Reading, _ now: ContinuousClock.Instant,
        _ placeOf: (OpaqueWindowId) -> Place?,
    ) -> WindowLifeStatus? {
        if listed.contains(id) { return .alive }
        if isBehind(id) { return .backgroundTab }
        guard let window = ids.backward[id] else { return nil } // Not a window until its app lists it
        if before[id] != .alive { return .onHiddenSpace }
        // The one that is left out may be a tab in its place: a click on a tab shows it before the button is up
        if reading.isWaitingForTheMouse { return .alive }
        if placeOf(window) == .popup { return .onHiddenSpace }
        for (shown, look) in reading.looks.sorted(by: { $0.key < $1.key }) {
            guard let inFront = ids.backward[shown] else { continue }
            switch verdict(id, shown, reading, placeOf) {
                case .tabs where placeOf(inFront) != .popup:
                    // The user merged the two windows. It keeps the place that it had, for when it's dragged out again
                    tabsBehind[inFront, default: []].formUnion((tabsBehind.removeValue(forKey: window) ?? []).union([id]))
                    for other in inDoubt(with: window) { putInDoubt(inFront, other) }
                    return .backgroundTab
                // One that comes back was in doubt already, or it isn't
                case .tabs, .noTabBar, .unknown: if !look.isBack { undecided[Pair(window, inFront)] = before[shown] == nil ? .appeared(at: now) : .known }
                case .twoWindows: break
            }
        }
        return .onHiddenSpace
    }

    private func verdict(_ gone: UInt32, _ shown: UInt32, _ reading: Reading, _ placeOf: (OpaqueWindowId) -> Place?) -> Verdict {
        guard let look = reading.looks[shown], look.inPlaceOf.contains(gone), let window = ids.backward[gone] else { return .twoWindows }
        let wasInMacosFullscreen = placeOf(window) == .inMacosFullscreen
        return if let isInMacosFullscreen = look.tabBar.isInMacosFullscreen, isInMacosFullscreen != wasInMacosFullscreen {
            .twoWindows // The tabs of a group are on the same Space. A window at the top of a screen without a menu bar can be as wide as the one in fullscreen
        } else if !reading.existing.contains(gone) {
            .tabs(.closed)
        } else if wasInMacosFullscreen && look.isBack {
            .unknown // All windows in fullscreen are in the same place: this one may have had its tabs all along, and an app may hide its tab bar there
        } else if let tabsCount = look.tabBar.tabsCount {
            tabsCount >= 2 ? .tabs(.tabBar) : .noTabBar
        } else {
            .unknown
        }
    }
}

extension NativeWindows.TabChange {
    /// What was sent went to the tab that isn't shown anymore. The next layout sends the frame to the one that is, which can have another one: Terminal takes the
    /// height of the tab bar off its window when the last tab but one is closed, and that is notified for the tab that stays, before it's this window. Sending
    /// it also ends a frame job that is still under way for the other tab. And a request to raise the window that is still under way would bring that tab back
    @MainActor func handOver() {
        windowsLogger.notice("window \(window.description, privacy: .public) shows another tab: \(shown), \(evidence.rawValue, privacy: .public)")
        guard let window = Window.get(byId: window) else { return }
        window.invalidateSentFrame()
        if macosFocus.isRaising(window.windowId) { window.nativeFocus() }
    }
}

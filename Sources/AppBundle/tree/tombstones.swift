import Common
import CoreGraphics

/// CRDT inspired tombstone-like status
///
/// The only difference between 'dead' and the windows that their app doesn't list is their cleanup policy:
/// 1. A window that isn't listed is never cleaned up
/// 2. dead is cleanuped up when we can guarantee that the screen is not locked
enum WindowLifeStatus {
    case dead // Closed windows OR Locked screen
    /// Its app doesn't list it: a native tab behind the one that is shown, which stands for it. Told by the frames, macOS
    /// doesn't say it: a window on a hidden Space that has the frame of a listed window of its app is taken for a tab
    case backgroundTab
    /// Its app doesn't list it: the macOS Space that is shown isn't the one of the window. E.g. every window of the desktop
    /// while the Space of a window in macOS fullscreen is shown
    case onHiddenSpace
    case alive

    var isInhabited: Bool {
        switch self {
            case .alive: true

            case .dead: false
            case .backgroundTab, .onHiddenSpace: false
        }
    }

    /// The user has it as a window of its own, whether it can be seen now or not
    var isWindowOfItsOwn: Bool {
        switch self {
            case .alive, .onHiddenSpace: true

            case .dead, .backgroundTab: false
        }
    }

    /// The life statuses of the windows of an app that exist
    /// - Parameter listed: the windows that the app lists, also ones that MarSpace doesn't know
    /// - Parameter before: what they were in the last refresh
    /// - Parameter frames: asks the window server. Only if the list changed, and there is a window that a tab could be behind
    static func of(
        _ existing: Set<UInt32>,
        listed: Set<UInt32>,
        before: [UInt32: WindowLifeStatus],
        frames: () -> [UInt32: CGRect],
    ) -> [UInt32: WindowLifeStatus] {
        let listed = listed.intersection(existing)
        let unlisted = existing.subtracting(listed)
        var result: [UInt32: WindowLifeStatus] = [:]
        for id in existing { result[id] = .alive }
        if unlisted.isEmpty { return result }
        let isListUnchanged = Set(before.lazy.filter { $0.value == .alive }.map(\.key)) == listed
        // A tab that was in the background stays one while its app lists nothing: the Space of its group is hidden too
        func known(_ id: UInt32) -> WindowLifeStatus? {
            switch before[id] {
                case .backgroundTab: .backgroundTab
                case .onHiddenSpace where isListUnchanged: .onHiddenSpace
                case .alive, .onHiddenSpace, .dead, nil: listed.isEmpty ? .onHiddenSpace : nil
            }
        }
        let unknown = unlisted.filter { id in
            result[id] = known(id)
            return result[id] == nil
        }
        if unknown.isEmpty { return result }
        let frames = frames()
        let listedFrames = listed.compactMap { frames[$0] }
        for id in unknown {
            let isBehind = frames[id].map { frame in listedFrames.contains { $0.isOfSameTabGroup(as: frame) } } ?? false
            result[id] = isBehind ? .backgroundTab : .onHiddenSpace
        }
        return result
    }

    /// `appeared` is listed now, and `gone` isn't anymore: one tab went to the background, or was closed, and another one of
    /// its group came to the front. A window that goes native fullscreen (to its own Space) and the other window of the app
    /// (on the previous Space) swap their visibility the same way, but their frames differ: they must not be merged into one
    /// window (the fullscreen window was registered again as a new window when it came back)
    static func isTabSwap(_ gone: UInt32, _ appeared: UInt32, _ statuses: [UInt32: WindowLifeStatus], frames: () -> [UInt32: CGRect]) -> Bool {
        if statuses[gone] == .onHiddenSpace { return false }
        let frames = frames()
        guard let goneFrame = frames[gone], let appearedFrame = frames[appeared] else { return true } // A closed tab has no frame anymore
        return goneFrame.isOfSameTabGroup(as: appearedFrame)
    }
}

/// The life statuses of the windows of an app, from one refresh to the next. By native window id
struct WindowLifeStatuses {
    private var ofLastRefresh: [UInt32: WindowLifeStatus] = [:]

    /// Another tab of a native tab group is in front: it takes the place of the window that went away
    struct TabSwap: Equatable {
        let gone: UInt32
        let appeared: UInt32
    }

    /// - Parameter isManaged: whether MarSpace has the window as a window with a place. A window without one hands nothing over:
    ///   e.g. the window that an app shows only while its window goes fullscreen (a popup, gone before the frames can be
    ///   compared) took the id of the window in fullscreen, which was registered again as a new window
    /// - Parameter frames: asks the window server, at most once
    /// - Returns: the statuses, without the window that a tab swap replaced
    mutating func refresh(
        existing: Set<UInt32>,
        listed: Set<UInt32>,
        isManaged: (UInt32) -> Bool,
        frames: () -> [UInt32: CGRect],
    ) -> (statuses: [UInt32: WindowLifeStatus], tabSwap: TabSwap?) {
        var answer: [UInt32: CGRect]? = nil
        func framesAskedOnce() -> [UInt32: CGRect] {
            if let answer { return answer }
            let asked = frames()
            answer = asked
            return asked
        }
        let before = ofLastRefresh
        var statuses = WindowLifeStatus.of(existing, listed: listed, before: before, frames: framesAskedOnce)
        ofLastRefresh = statuses
        let noLongerAlive = before.filter { (id, lifeStatus) in lifeStatus == .alive && statuses[id] != .alive }
        let becameAlive = statuses.filter { (id, lifeStatus) in lifeStatus == .alive && before[id] != .alive }
        guard let gone = noLongerAlive.singleOrNil()?.key, let appeared = becameAlive.singleOrNil()?.key else { return (statuses, nil) }
        guard isManaged(gone) else {
            windowsLogger.info("not a native tab swap (not a managed window): \(gone) -> \(appeared)")
            return (statuses, nil)
        }
        guard WindowLifeStatus.isTabSwap(gone, appeared, statuses, frames: framesAskedOnce) else {
            windowsLogger.info("not a native tab swap (different frames): \(gone) -> \(appeared)")
            return (statuses, nil)
        }
        windowsLogger.info("native tab swap: \(gone) -> \(appeared)")
        statuses[gone] = nil
        return (statuses, TabSwap(gone: gone, appeared: appeared))
    }
}

extension WindowLifeStatuses.TabSwap {
    /// The window of the tab that went away is the window of the one that appeared. The frame that was sent went to the tab
    /// that is gone: the next layout sends it to the one that is there now, which can have another one. Terminal takes the
    /// height of the tab bar off its window when the last tab but one is closed, and that is notified for the tab that
    /// stays, before it's this window
    /// - Parameter nativeIds: the native windows of the app, by the ids of their windows
    @MainActor
    func handOver(in nativeIds: inout BiDictionary<OpaqueWindowId, UInt32>) {
        // Only a window with a place has something to hand over (see `isManaged` of `refresh`)
        let windowId = nativeIds.backward[gone].orDie("The tab that went away isn't a window of MarSpace")
        let window = Window.get(byId: windowId).orDie("The tab that went away isn't a managed window")
        nativeIds.put(windowId, appeared)
        window.invalidateSentFrame()
    }
}

extension CGRect {
    /// The tabs of a native tab group share the frame
    func isOfSameTabGroup(as other: CGRect) -> Bool {
        abs(minX - other.minX) <= 2 && abs(minY - other.minY) <= 2 && abs(width - other.width) <= 2 && abs(height - other.height) <= 2
    }
}

/// TilingContainer tombstones
enum TilingContainerLifeStatus {
    /// Tombstone derived from WindowLifeStatus
    case deadOrInvisible
    /// must be flattened by normalization, but cannot since it contains half-dead children
    /// These types of containers must be transparent for ascensions and descensions
    /// These containers contain only a single alive child
    case mustBeFlattened
    case alive

    /// isInhabited is a building metaphore - mustBeFlattened contains a *single* stubborn tenant (child) that refuses to leave
    var isInhabited: Bool {
        switch self {
            case .mustBeFlattened: true
            case .alive: true

            case .deadOrInvisible: false
        }
    }
}

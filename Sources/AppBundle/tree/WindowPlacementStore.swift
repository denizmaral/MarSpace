import AppKit
import Common

/// The workspace (and the floating state) of a window, persisted across AeroSpace restarts
struct WindowPlacement: Equatable, Sendable {
    let nativeWindowId: UInt32
    let pid: Int32
    let workspace: String
    let isFloating: Bool
    /// See ``PinCommand``
    var isPinned = false
    /// See ``Window/isFloatedByWorkspaceLayout``
    var isFloatedByWorkspaceLayout = false
    /// See ``Window/poppedOut``: true if it was a tile, false if it was floating, nil if it isn't popped out
    var poppedOutOfTile: Bool? = nil
}

extension WindowPlacement {
    init(of window: Window, nativeWindowId: UInt32, on workspace: Workspace) {
        // Also while its app is hidden: it came back as a tile
        let isFloating = window.isOneOfTheFloatingWindows
        self.init(
            nativeWindowId: nativeWindowId,
            pid: window.app.pid,
            workspace: workspace.name,
            isFloating: isFloating,
            isPinned: window.isPinned,
            isFloatedByWorkspaceLayout: window.isFloatedByWorkspaceLayout,
            poppedOutOfTile: isFloating ? window.poppedOut.map { $0 == .tile } : nil,
        )
    }
}

/// Immutable, memory-mapped set of window placements, and the tiling trees of the workspaces.
///
/// Binary format (little-endian):
/// ```
/// Header (32 bytes, also in version 4, whose trees have no away windows; 28 bytes in version 3, which has no workspace
/// layouts; 24 bytes in version 2, which has no trees):
///   magic:         UInt32 "MSWP"
///   version:       UInt16 (5)
///   reserved:      UInt16
///   count:         UInt32
///   blobLength:    UInt32
///   bootSession:   UInt64  (FNV-1a of kern.bootsessionuuid. Window ids and pids are reused after a reboot)
///   treesLength:   UInt32
///   layoutsLength: UInt32
/// Records (16 bytes each, sorted by nativeWindowId for binary search):
///   nativeWindowId: UInt32
///   pid:            Int32
///   nameOffset:     UInt32  (into the blob)
///   nameLength:     UInt16
///   flags:          UInt8   (bit 0: floating, bit 1: pinned, bit 2: floated by the workspace layout, bit 3: popped out,
///                            bit 4: popped out of a tile)
///   padding:        UInt8
/// Blob:
///   UTF-8 workspace names
/// Trees (see ``TilingTreeSnapshot``)
/// Workspace layouts (see ``WorkspaceLayoutRecord``)
/// ```
struct WindowPlacementSnapshot: Sendable {
    fileprivate let data: Data
    let count: Int
    let bootSession: UInt64
    private let headerSize: Int
    private let blobStart: Int
    private let treesStart: Int
    private let layoutsStart: Int

    private static let magic: UInt32 = 0x5057_534D // "MSWP" little-endian
    private static let version: UInt16 = 5
    /// Still read: the files that the previous versions of MarSpace wrote, when MarSpace is updated
    /// The trees have no away windows
    private static let versionWithoutAwayWindows: UInt16 = 4
    private static let versionWithoutLayouts: UInt16 = 3
    private static let versionWithoutTrees: UInt16 = 2
    private static let headerSize = 32
    private static let headerSizeWithoutLayouts = 28
    private static let headerSizeWithoutTrees = 24
    private static let recordSize = 16

    /// Validates the header. `data` can be (and normally is) a memory mapping. Nothing is copied
    init?(data: Data) {
        guard data.count >= Self.headerSizeWithoutTrees, data.loadLE(UInt32.self, at: 0) == Self.magic else { return nil }
        let headerSize: Int
        switch data.loadLE(UInt16.self, at: 4) {
            case Self.version, Self.versionWithoutAwayWindows: headerSize = Self.headerSize
            case Self.versionWithoutLayouts: headerSize = Self.headerSizeWithoutLayouts
            case Self.versionWithoutTrees: headerSize = Self.headerSizeWithoutTrees
            default: return nil
        }
        guard data.count >= headerSize else { return nil }
        let count = Int(data.loadLE(UInt32.self, at: 8))
        let blobLength = Int(data.loadLE(UInt32.self, at: 12))
        let treesLength = headerSize >= Self.headerSizeWithoutLayouts ? Int(data.loadLE(UInt32.self, at: 24)) : 0
        let layoutsLength = headerSize >= Self.headerSize ? Int(data.loadLE(UInt32.self, at: 28)) : 0
        let blobStart = headerSize + count * Self.recordSize
        guard data.count == blobStart + blobLength + treesLength + layoutsLength else { return nil }
        self.data = data
        self.count = count
        self.bootSession = data.loadLE(UInt64.self, at: 16)
        self.headerSize = headerSize
        self.blobStart = blobStart
        self.treesStart = blobStart + blobLength
        self.layoutsStart = blobStart + blobLength + treesLength
    }

    /// The tiling trees of the workspaces. Empty if there are none, or if they can't be read
    var trees: [PersistedTilingTree] {
        treesStart == layoutsStart
            ? []
            : [PersistedTilingTree](decoding: data[(data.startIndex + treesStart) ..< (data.startIndex + layoutsStart)]) ?? []
    }

    /// The layouts that `workspace-layout` gave the workspaces. Empty if there are none, or if they can't be read
    var workspaceLayouts: [WorkspaceLayoutRecord] {
        layoutsStart == data.count ? [] : [WorkspaceLayoutRecord](decoding: data[(data.startIndex + layoutsStart)...]) ?? []
    }

    /// Binary search by the native window id. The pid protects against window ids of terminated apps
    func placement(nativeWindowId: UInt32, pid: Int32) -> WindowPlacement? {
        var low = 0
        var high = count - 1
        while low <= high {
            let mid = (low + high) / 2
            let id = data.loadLE(UInt32.self, at: headerSize + mid * Self.recordSize)
            if id < nativeWindowId {
                low = mid + 1
            } else if id > nativeWindowId {
                high = mid - 1
            } else {
                let record = self.record(at: mid)
                return record.pid == pid ? record : nil
            }
        }
        return nil
    }

    var all: [WindowPlacement] { (0 ..< count).map(record(at:)) }

    private func record(at index: Int) -> WindowPlacement {
        let offset = headerSize + index * Self.recordSize
        let nameOffset = Int(data.loadLE(UInt32.self, at: offset + 8))
        let nameLength = Int(data.loadLE(UInt16.self, at: offset + 12))
        let nameStart = blobStart + nameOffset
        let name = nameStart + nameLength <= treesStart
            ? String(decoding: data[(data.startIndex + nameStart) ..< (data.startIndex + nameStart + nameLength)], as: UTF8.self)
            : ""
        return WindowPlacement(
            nativeWindowId: data.loadLE(UInt32.self, at: offset),
            pid: Int32(bitPattern: data.loadLE(UInt32.self, at: offset + 4)),
            workspace: name,
            isFloating: data.loadLE(UInt8.self, at: offset + 14) & 1 != 0,
            isPinned: data.loadLE(UInt8.self, at: offset + 14) & 2 != 0,
            isFloatedByWorkspaceLayout: data.loadLE(UInt8.self, at: offset + 14) & 4 != 0,
            poppedOutOfTile: data.loadLE(UInt8.self, at: offset + 14) & 8 != 0 ? data.loadLE(UInt8.self, at: offset + 14) & 16 != 0 : nil,
        )
    }

    /// `placements` must be sorted by nativeWindowId and must not contain duplicate ids
    static func encode(
        _ placements: [WindowPlacement],
        trees: [PersistedTilingTree] = [],
        layouts: [WorkspaceLayoutRecord] = [],
        bootSession: UInt64,
    ) -> Data {
        let trees = trees.isEmpty ? Data() : trees.encoded()
        let layouts = layouts.isEmpty ? Data() : layouts.encoded()
        var records = Data(capacity: placements.count * recordSize)
        var blob = Data()
        for placement in placements {
            let name = Data(placement.workspace.utf8)
            records.appendLE(placement.nativeWindowId)
            records.appendLE(UInt32(bitPattern: placement.pid))
            records.appendLE(UInt32(blob.count))
            records.appendLE(UInt16(clamping: name.count))
            let poppedOut: UInt8 = switch placement.poppedOutOfTile {
                case nil: 0
                case false?: 8
                case true?: 8 | 16
            }
            records.appendLE(UInt8((placement.isFloating ? 1 : 0) | (placement.isPinned ? 2 : 0) | (placement.isFloatedByWorkspaceLayout ? 4 : 0)) | poppedOut)
            records.appendLE(UInt8(0))
            blob.append(name.prefix(Int(UInt16.max)))
        }
        var result = Data(capacity: headerSize + records.count + blob.count + trees.count + layouts.count)
        result.appendLE(magic)
        result.appendLE(version)
        result.appendLE(UInt16(0))
        result.appendLE(UInt32(placements.count))
        result.appendLE(UInt32(blob.count))
        result.appendLE(bootSession)
        result.appendLE(UInt32(trees.count))
        result.appendLE(UInt32(layouts.count))
        result.append(records)
        result.append(blob)
        result.append(trees)
        result.append(layouts)
        return result
    }
}

/// The placement file for one run of MarSpace. The first snapshot stays mapped for windows that show up later.
final class WindowPlacementFile {
    /// Naming the file doesn't open it.
    struct Location {
        let url: URL
        // 0.0.9 was the last release to write to Caches. Remove the fallback and unlink when upgrades from
        // 0.0.9 and earlier are retired. They matter only for an update without a restart of the Mac.
        let earlierUrl: URL

        init(folder: AppFolder, caches: URL, appId: String = aeroSpaceAppId) {
            let name = "window-placement.bin"
            url = folder.file(name, appId: appId)
            earlierUrl = caches.appending(path: name)
        }
    }

    static let applicationSupport = Location(folder: .applicationSupport, caches: cachesFolder)

    struct Contents: Equatable {
        let placements: [WindowPlacement]
        let trees: [PersistedTilingTree]
        let layouts: [WorkspaceLayoutRecord]

        fileprivate func encoded(bootSession: UInt64) -> Data {
            WindowPlacementSnapshot.encode(placements, trees: trees, layouts: layouts, bootSession: bootSession)
        }
    }

    enum Event: Equatable {
        case failed(String)
        case recovered
        case restoredMissingFile

        func log() {
            switch self {
                case .failed(let reason): perfLogger.error("Can't persist window placement: \(reason, privacy: .public)")
                case .recovered: perfLogger.notice("Window placement can be saved again")
                case .restoredMissingFile: perfLogger.notice("Rewrote the missing window placement file")
            }
        }
    }

    /// Only the file in Application Support. A copy from Caches is its first write, even with no windows in sight.
    private enum History { case unseen, read, written }
    private var history = History.unseen
    private let location: Location
    private let path: String
    private let bootSession: UInt64
    private let report: (Event) -> Void
    private var retryAt: ContinuousClock.Instant?
    let previousRun: WindowPlacementSnapshot?
    private(set) var lastPersisted: Contents?

    init(_ location: Location, bootSession: UInt64, report: @escaping (Event) -> Void = { $0.log() }) {
        self.location = location
        path = location.url.path
        self.bootSession = bootSession
        self.report = report
        do {
            let saved = try Self.read(location.url)
            if saved != nil { history = .read }
            let data = try saved ?? Self.read(location.earlierUrl)
            previousRun = data.flatMap(WindowPlacementSnapshot.init(data:)).flatMap { $0.bootSession == bootSession ? $0 : nil }
        } catch {
            perfLogger.error("Can't read window placement: \(error.localizedDescription, privacy: .public)")
            previousRun = nil
        }
    }

    private static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    /// After a failure, try at most as often as the regular full sweep, even during a drag. The next session
    /// after the pause takes the latest placements. No timer, and no clock read while writes succeed.
    func persistIfChanged(_ current: @autoclosure () -> Contents?, now: @autoclosure () -> ContinuousClock.Instant = .now) {
        if let retryAt, now() < retryAt { return }
        // With no windows in sight, keep the last good file, even if only the mapping of the previous run is left.
        let next = current() ?? lastPersisted
        if next == nil && previousRun == nil { return }
        do {
            let missing = try isMissing()
            if !missing && next == lastPersisted { return }
            guard let data = next?.encoded(bootSession: bootSession) ?? previousRun?.data else { return }
            try write(data)
            lastPersisted = next
            let restored = missing && history != .unseen
            history = .written
            if restored { report(.restoredMissingFile) }
            if retryAt != nil {
                retryAt = nil
                report(.recovered)
            }
        } catch {
            if retryAt == nil { report(.failed(error.localizedDescription)) }
            retryAt = now() + RefreshScope.fullSweepInterval
        }
    }

    /// One lookup on the saved path. A lost file is worth reporting even when the layout changed too.
    private func isMissing() throws -> Bool {
        if unsafe access(path, F_OK) == 0 { return false }
        guard errno == ENOENT else { throw POSIXError.last }
        return true
    }

    private func write(_ data: Data) throws {
        try AppFolder(url: location.url.deletingLastPathComponent()).make()
        try data.write(to: location.url, options: .atomic)
        if history != .written, unsafe unlink(location.earlierUrl.path) != 0, errno != ENOENT {
            let reason = lastPosixError()
            perfLogger.error("Can't remove the old window placement: \(reason, privacy: .public)")
        }
    }
}

/// Remembers the workspace of every window, and the tiling tree of every workspace, in a memory-mapped file.
///
/// AeroSpace only sees windows on the active macOS Space, and it loses its model on restart. Without the store, the
/// windows that it detects after a restart (or later: after a native fullscreen Space, after the lock screen) are put
/// on the focused workspace. With the store, every window goes back to its own workspace, and the windows that are
/// there when MarSpace starts go back to their places in the layout, with their sizes
/// (``restoreTilingTreesOfPreviousRunIfPending()``).
///
/// The file of the previous run is memory-mapped once at startup (zero copy, no parsing). It's rewritten atomically
/// when the placements change or the file disappears.
@MainActor
enum WindowPlacementStore {
    enum Source {
        case file(WindowPlacementFile)
        case snapshot(WindowPlacementSnapshot?)
    }

    private static var source: Source = isUnitTest
        ? .snapshot(nil)
        : .file(.init(WindowPlacementFile.applicationSupport, bootSession: bootSession))

    /// Identifies the macOS boot session. Window ids and pids are reused after a reboot, the placements of another boot
    /// are useless. Unlike kern.boottime, the boot session uuid doesn't shift when the clock is adjusted
    private static let bootSession: UInt64 = {
        var buffer = [UInt8](repeating: 0, count: 64)
        var size = buffer.count
        guard unsafe sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return 0 }
        return buffer.prefix { $0 != 0 }.reduce(0xCBF2_9CE4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }()

    /// The placements of the previous run (of this boot)
    private static var previousRun: WindowPlacementSnapshot? {
        switch source {
            case .file(let file): file.previousRun
            case .snapshot(let snapshot): snapshot
        }
    }
    /// Windows of the previous run that were detected in this run
    private static var restoredWindowIds: Set<UInt32> = []
    private static var didRestoreTilingTrees = false

    static func startForTest(_ source: Source) {
        check(isUnitTest)
        self.source = source
        restoredWindowIds = []
        didRestoreTilingTrees = false
    }

    /// A previous run without a file to write at the end of a session.
    static func startForTest(after previousRun: WindowPlacementSnapshot?) {
        startForTest(.snapshot(previousRun))
    }

    /// Puts the tiling windows back where they were in the layout of the previous run. Done once, when the windows that
    /// are there at the start of MarSpace are registered (in an arbitrary order, each one placed like a new window), before
    /// the first layout and before the placements are persisted again. A window that shows up later (it was on another
    /// macOS Space) goes to its workspace, as a new window. Only the first call restores: the session that follows the
    /// startup session is a startup session too, and the layout may have changed meanwhile (the commands after startup)
    ///
    /// The windows of the previous run may not be there yet: the screen is locked when MarSpace starts (it sees no window
    /// then), or a macOS fullscreen Space is shown. Then the complete refresh sessions try again, until one of them sees a
    /// window of the previous run (the screen is unlocked). The trees were restored only by the startup session: after a
    /// restart behind the lock screen, the windows came back as new windows, without their layout
    static func restoreTilingTreesOfPreviousRunIfPending() {
        if didRestoreTilingTrees { return }
        guard let previousRun else {
            didRestoreTilingTrees = true
            return
        }
        let isAnyWindowOfPreviousRunThere = MacWindow.allWindowsMap.values.contains { window in
            nativeWindowId(of: window).flatMap { previousRun.placement(nativeWindowId: $0, pid: window.macApp.pid) } != nil
        }
        guard isAnyWindowOfPreviousRunThere else { return }
        didRestoreTilingTrees = true
        for tree in previousRun.trees {
            Workspace.get(byName: tree.workspace).restoreTilingTree(tree, windowId: nativeWindowId(of:))
        }
        // The trees that the workspaces remember for their other layouts, with the windows that are there
        var windowIds: [UInt32: OpaqueWindowId] = [:]
        for window in MacWindow.allWindowsMap.values {
            if let nativeWindowId = nativeWindowId(of: window) { windowIds[nativeWindowId] = window.windowId }
        }
        for record in previousRun.workspaceLayouts {
            for (layout, tree) in record.trees {
                workspaceLayoutMemories[record.workspace, default: WorkspaceLayoutMemory()].trees[layout] = tree.mapWindowIds { windowIds[$0] }
            }
        }
        // The focus was taken from macOS before: the focused window stays the most recent one of its workspace
        globalFocus.windowOrNil?.markAsMostRecentChild()
    }

    /// The layouts that `workspace-layout` gave the workspaces in the previous run. Before the first window is registered
    /// and before the first command runs: a window that a floating workspace floated must not be tiled because its
    /// workspace doesn't float yet (see ``Workspace/applyFloatingLayouts()``)
    static func restoreWorkspaceLayoutsOfPreviousRun() {
        for record in previousRun?.workspaceLayouts ?? [] where record.chosen != nil {
            workspaceLayoutMemories[record.workspace, default: WorkspaceLayoutMemory()].chosen = record.chosen
        }
    }

    private static func nativeWindowId(of window: Window) -> UInt32? {
        (window as? MacWindow).flatMap { $0.macApp.nativeWindowId(of: $0.windowId) }
    }

    /// The layouts that `workspace-layout` gave the workspaces, and the trees that they remember, with native ids. In
    /// the order of the names: the file changes only when they change
    private static func workspaceLayoutRecords() -> [WorkspaceLayoutRecord] {
        workspaceLayoutMemories.sorted { $0.key < $1.key }.compactMap { name, memory in
            var trees: [WorkspaceLayout: PersistedTilingTree] = [:]
            for (layout, tree) in memory.trees {
                trees[layout] = tree.mapWindowIds { Window.get(byId: $0).flatMap(nativeWindowId(of:)) }
            }
            return memory.chosen == nil && trees.isEmpty ? nil : WorkspaceLayoutRecord(workspace: name, chosen: memory.chosen, trees: trees)
        }
    }

    /// The placement of the window in the previous run. Only the first registration of the window in this run is
    /// restored (see ``markRestored(_:_:)``): later, the window may be moved, its previous run placement is outdated
    static func previousPlacement(of windowId: OpaqueWindowId, _ macApp: MacApp) -> WindowPlacement? {
        guard let previousRun,
              let nativeWindowId = macApp.nativeWindowId(of: windowId),
              !restoredWindowIds.contains(nativeWindowId)
        else { return nil }
        return previousRun.placement(nativeWindowId: nativeWindowId, pid: macApp.pid)
    }

    /// Call it after the window with the previous placement is registered (the registration may be canceled before)
    static func markRestored(_ windowId: OpaqueWindowId, _ macApp: MacApp) {
        if let nativeWindowId = macApp.nativeWindowId(of: windowId) { restoredWindowIds.insert(nativeWindowId) }
    }

    /// Called at the end of refresh sessions. O(windows) in-memory comparison and one existence check.
    static func persistIfChanged() {
        guard case .file(let file) = source else { return }
        file.persistIfChanged(currentPlacements(lastPersistedTrees: file.lastPersisted?.trees ?? []))
    }

    private static func currentPlacements(lastPersistedTrees: [PersistedTilingTree]) -> WindowPlacementFile.Contents? {
        var placements: [WindowPlacement] = []
        placements.reserveCapacity(MacWindow.allWindowsMap.count)
        // The windows of each workspace: not a walk up to the workspace from every window. The windows that aren't on a
        // workspace (minimized, popups) have no placement
        for workspace in Workspace.all {
            for case let window as MacWindow in workspace.allLeafWindowsRecursive where MacWindow.allWindowsMap[window.windowId] === window {
                guard let nativeWindowId = window.macApp.nativeWindowId(of: window.windowId) else { continue }
                placements.append(WindowPlacement(of: window, nativeWindowId: nativeWindowId, on: workspace))
            }
        }
        // E.g. the lock screen: all windows are temporarily invisible. Keep the last persisted placement
        if placements.isEmpty { return nil }
        // Keep the windows of the previous run that are not detected yet (e.g. on other macOS Spaces)
        if let previousRun {
            let liveIds = Set(placements.map(\.nativeWindowId))
            for placement in previousRun.all
                where !liveIds.contains(placement.nativeWindowId) &&
                !restoredWindowIds.contains(placement.nativeWindowId) &&
                RunningApps.isRunning(pid: placement.pid)
            {
                placements.append(placement)
            }
        }
        placements.sort { $0.nativeWindowId < $1.nativeWindowId }
        // While a window is resized with the mouse, every mouse move changes the weights: the trees are persisted when
        // the button is released (a refresh session follows)
        let trees: [PersistedTilingTree]
        if currentlyManipulatedWithMouseWindowId == nil {
            let comingBack = Workspace.floatingWindowsComingBack()
            trees = Workspace.all.compactMap { $0.tilingTreeSnapshot(windowId: nativeWindowId(of:), comingBack: comingBack[ObjectIdentifier($0)] ?? []) }
        } else {
            trees = lastPersistedTrees
        }
        return .init(placements: placements, trees: trees, layouts: workspaceLayoutRecords())
    }
}

extension Data {
    /// Little-endian load at a byte offset (unaligned). The caller checks the bounds
    func loadLE<T: FixedWidthInteger>(_: T.Type, at offset: Int) -> T {
        var value: T = 0
        for byteIndex in 0 ..< MemoryLayout<T>.size {
            value |= T(self[startIndex + offset + byteIndex]) << (byteIndex * 8)
        }
        return value
    }

    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        for byteIndex in 0 ..< MemoryLayout<T>.size {
            append(UInt8(truncatingIfNeeded: value >> (byteIndex * 8)))
        }
    }
}

@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowPlacementStoreTest {
    init() { setUpWorkspacesForTests() }

    private let placements = [
        WindowPlacement(nativeWindowId: 7, pid: 100, workspace: "1", isFloating: false),
        WindowPlacement(nativeWindowId: 42, pid: 200, workspace: "T", isFloating: false),
        WindowPlacement(nativeWindowId: 43, pid: 200, workspace: "Übersicht 📋", isFloating: true),
        WindowPlacement(nativeWindowId: 0xFFFF_FFFF, pid: -1, workspace: "", isFloating: true),
    ]

    @Test func testRoundTrip() throws {
        let snapshot = try #require(WindowPlacementSnapshot(data: WindowPlacementSnapshot.encode(placements, bootSession: 1_762_700_000)))
        assertEquals(snapshot.count, 4)
        assertEquals(snapshot.bootSession, 1_762_700_000)
        assertEquals(snapshot.all, placements)
    }

    @Test func testLookup() throws {
        let snapshot = try #require(WindowPlacementSnapshot(data: WindowPlacementSnapshot.encode(placements, bootSession: 1_762_700_000)))
        for placement in placements {
            assertEquals(snapshot.placement(nativeWindowId: placement.nativeWindowId, pid: placement.pid), placement)
        }
        assertNil(snapshot.placement(nativeWindowId: 8, pid: 100))
        assertNil(snapshot.placement(nativeWindowId: 0, pid: 100))
        // The window id belongs to another (terminated) process
        assertNil(snapshot.placement(nativeWindowId: 42, pid: 201))
    }

    @Test func testEmpty() throws {
        let snapshot = try #require(WindowPlacementSnapshot(data: WindowPlacementSnapshot.encode([], bootSession: 0)))
        assertEquals(snapshot.count, 0)
        assertNil(snapshot.placement(nativeWindowId: 1, pid: 1))
    }

    @Test func testRejectsCorruptedData() {
        let data = WindowPlacementSnapshot.encode(placements, bootSession: 1_762_700_000)
        #expect(WindowPlacementSnapshot(data: Data()) == nil)
        #expect(WindowPlacementSnapshot(data: data.dropLast()) == nil) // Truncated
        #expect(WindowPlacementSnapshot(data: data + [0]) == nil) // Trailing garbage
        var badMagic = data
        badMagic[0] ^= 0xFF
        #expect(WindowPlacementSnapshot(data: badMagic) == nil)
        var badVersion = data
        badVersion[4] = 99
        #expect(WindowPlacementSnapshot(data: badVersion) == nil)
    }

    /// The mapping of a file is a Data slice that doesn't start at index 0
    @Test func testSliceWithNonZeroStartIndex() throws {
        let encoded = WindowPlacementSnapshot.encode(placements, bootSession: 1_762_700_000)
        let slice = (Data([0xAB, 0xCD]) + encoded).dropFirst(2)
        let snapshot = try #require(WindowPlacementSnapshot(data: Data(slice)))
        assertEquals(snapshot.all, placements)
        let rawSlice = try #require(WindowPlacementSnapshot(data: slice))
        assertEquals(rawSlice.all, placements)
    }

    @Test func testLittleEndian() {
        var data = Data()
        data.appendLE(UInt32(0x0102_0304))
        assertEquals(Array(data), [0x04, 0x03, 0x02, 0x01])
        assertEquals(data.loadLE(UInt32.self, at: 0), 0x0102_0304)
    }

    // MARK: - The file across refresh sessions and restarts

    private let root = FileManager.default.temporaryDirectory.appending(path: "WindowPlacementStoreTest-\(UUID().uuidString)")
    private var folder: AppFolder { AppFolder(url: root.appending(path: "Support")) }
    private var caches: URL { root.appending(path: "Caches") }
    private var old: URL { caches.appending(path: "window-placement.bin") }
    private var saved: URL { folder.url.appending(path: "\(stableAeroSpaceAppId).window-placement.bin") }
    private func remove() { try? FileManager.default.removeItem(at: root) }

    private var location: WindowPlacementFile.Location {
        .init(folder: folder, caches: caches, appId: stableAeroSpaceAppId)
    }

    private func start(bootSession: UInt64 = 1) -> WindowPlacementFile {
        WindowPlacementFile(location, bootSession: bootSession)
    }

    private var current: WindowPlacementFile.Contents {
        let tree = PersistedTilingTree(
            workspace: "T", mostRecentWindow: 42,
            root: .init(orientation: .v, layout: .tiles, weight: 1, children: [.window(id: 42, weight: 2)]),
        )
        return .init(placements: placements, trees: [tree], layouts: [.init(workspace: "T", chosen: .tiling, trees: [:])])
    }

    private func saveInCaches() throws {
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try WindowPlacementSnapshot.encode(placements, trees: current.trees, bootSession: 1).write(to: old)
    }

    @Test func testThePlacementFileIsInApplicationSupport() {
        let location = WindowPlacementFile.applicationSupport
        assertEquals(location.url, AppFolder.applicationSupport.url.appending(path: "\(aeroSpaceAppId).window-placement.bin"))
        assertEquals(location.earlierUrl, cachesFolder.appending(path: "window-placement.bin"))
    }

    @Test func testTheFirstSuccessfulWriteRetiresTheCache() throws {
        defer { remove() }
        try saveInCaches()
        #expect(start(bootSession: 2).previousRun == nil)
        let file = start()
        assertEquals(file.previousRun?.all, placements)
        assertEquals(file.previousRun?.trees, current.trees)
        try Data().write(to: folder.url) // The folder can't be made
        let now = ContinuousClock.now
        file.persistIfChanged(current, now: now)
        #expect(file.lastPersisted == nil)
        assertEquals(try WindowPlacementSnapshot(data: Data(contentsOf: old))?.all, placements)
        try FileManager.default.removeItem(at: folder.url)
        file.persistIfChanged(current, now: now + RefreshScope.fullSweepInterval)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        let snapshot = try #require(WindowPlacementSnapshot(data: Data(contentsOf: saved)))
        assertEquals(snapshot.all, placements)
        assertEquals(snapshot.trees, current.trees)
        assertEquals(snapshot.workspaceLayouts, current.layouts)
        assertEquals(file.previousRun?.all, placements) // Still available for windows on other macOS Spaces
        assertEquals(file.previousRun?.workspaceLayouts, [])
    }

    @Test func testOnlyAMissingFileFallsBackToTheCache() throws {
        defer { remove() }
        try saveInCaches()
        try folder.make()
        try WindowPlacementSnapshot.encode([placements[1]], bootSession: 2).write(to: saved)
        assertEquals(start(bootSession: 2).previousRun?.all, [placements[1]])
        #expect(start().previousRun == nil) // Another boot
        try Data([0]).write(to: saved)
        #expect(start().previousRun == nil) // Damaged
        try FileManager.default.removeItem(at: saved)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
        #expect(start().previousRun == nil) // Can't be read
    }

    @Test func testAFailedWriteIsRetriedEvenWhenTheOlderFileIsThere() throws {
        defer { remove() }
        var events: [WindowPlacementFile.Event] = []
        let file = WindowPlacementFile(location, bootSession: 1) { events.append($0) }
        let before = WindowPlacementFile.Contents(placements: placements, trees: [], layouts: [])
        file.persistIfChanged(before)
        let aside = root.appending(path: "aside")
        try FileManager.default.moveItem(at: saved, to: aside)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
        let now = ContinuousClock.now
        file.persistIfChanged(current, now: now)
        let failure = try #require(events.first)
        guard case .failed(let reason) = failure else { Issue.record("Expected a write failure"); return }
        #expect(!reason.isEmpty)
        let retry = now + RefreshScope.fullSweepInterval
        file.persistIfChanged(current, now: retry) // Still can't write
        assertEquals(events, [failure])
        assertEquals(file.lastPersisted, before)
        try FileManager.default.removeItem(at: saved)
        try FileManager.default.moveItem(at: aside, to: saved)
        let nextRetry = retry + RefreshScope.fullSweepInterval
        file.persistIfChanged(current, now: nextRetry - .nanoseconds(1))
        assertEquals(start().previousRun?.trees, [])
        file.persistIfChanged(current, now: nextRetry)
        assertEquals(start().previousRun?.trees, current.trees)
        assertEquals(events, [failure, .recovered])
    }

    @Test func testSessionsDuringThePauseSkipTheSnapshotAndTheRetryTakesTheLatest() throws {
        defer { remove() }
        let file = start()
        try folder.make()
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
        let now = ContinuousClock.now
        file.persistIfChanged(current, now: now)
        try FileManager.default.removeItem(at: saved)
        var collected = 0
        func collect() -> WindowPlacementFile.Contents {
            collected += 1
            return .init(placements: [placements[1]], trees: [], layouts: [])
        }
        for _ in 0 ..< 100 { file.persistIfChanged(collect(), now: now) }
        assertEquals(collected, 0)
        #expect(!FileManager.default.fileExists(atPath: saved.path))
        file.persistIfChanged(collect(), now: now + RefreshScope.fullSweepInterval)
        assertEquals(collected, 1)
        assertEquals(start().previousRun?.all, [placements[1]])
    }

    @Test func testAnUnchangedLayoutIsWrittenAgainOnlyIfTheFileIsGone() throws {
        defer { remove() }
        var events: [WindowPlacementFile.Event] = []
        let file = WindowPlacementFile(location, bootSession: 1) { events.append($0) }
        file.persistIfChanged(current)
        let number = try #require(FileManager.default.attributesOfItem(atPath: saved.path)[.systemFileNumber] as? NSNumber)
        file.persistIfChanged(current)
        assertEquals(try FileManager.default.attributesOfItem(atPath: saved.path)[.systemFileNumber] as? NSNumber, number)
        assertEquals(events, [])
        try FileManager.default.removeItem(at: saved)
        file.persistIfChanged(current)
        assertEquals(events, [.restoredMissingFile])
        let snapshot = try #require(start().previousRun)
        assertEquals(snapshot.all, placements)
        assertEquals(snapshot.trees, current.trees)
        assertEquals(snapshot.workspaceLayouts, current.layouts)
    }

    @Test func testOnlyALostFileIsReportedWhenTheScreenIsLockedDuringAnUpdate() throws {
        defer {
            WindowPlacementStore.startForTest(after: nil)
            remove()
        }
        try saveInCaches()
        var events: [WindowPlacementFile.Event] = []
        let file = WindowPlacementFile(location, bootSession: 1) { events.append($0) }
        WindowPlacementStore.startForTest(.file(file))
        WindowPlacementStore.persistIfChanged() // The first copy in Application Support
        assertEquals(events, [])
        assertEquals(start().previousRun?.trees, current.trees)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        try FileManager.default.removeItem(at: saved)
        WindowPlacementStore.persistIfChanged()
        assertEquals(events, [.restoredMissingFile])
        assertEquals(start().previousRun?.all, placements)
    }

    @Test func testALostFileIsReportedEvenWhenTheLayoutChanged() throws {
        defer { remove() }
        var events: [WindowPlacementFile.Event] = []
        let file = WindowPlacementFile(location, bootSession: 1) { events.append($0) }
        file.persistIfChanged(.init(placements: placements, trees: [], layouts: []))
        try FileManager.default.removeItem(at: saved)
        file.persistIfChanged(current)
        assertEquals(events, [.restoredMissingFile])
        assertEquals(start().previousRun?.trees, current.trees)
    }

    @Test func testWhileTheScreenIsLockedTheLastKnownPlacementSurvives() throws {
        defer {
            WindowPlacementStore.startForTest(after: nil)
            remove()
        }
        let file = start()
        WindowPlacementStore.startForTest(.file(file))
        WindowPlacementStore.persistIfChanged()
        #expect(!FileManager.default.fileExists(atPath: saved.path))
        file.persistIfChanged(current)
        try FileManager.default.removeItem(at: saved)
        WindowPlacementStore.persistIfChanged()
        let next = start()
        assertEquals(next.previousRun?.trees, current.trees)
        WindowPlacementStore.startForTest(.file(next))
        try FileManager.default.removeItem(at: saved)
        config.defaultWorkspaceLayout = .scrolling
        WindowPlacementStore.restoreWorkspaceLayoutsOfPreviousRun()
        assertEquals(Workspace.get(byName: "T").workspaceLayout, .tiling)
        WindowPlacementStore.persistIfChanged() // No window seen yet since the restart
        assertEquals(start().previousRun?.trees, current.trees)
    }

    @Test func testTheStoreCanRestoreFromASnapshotAlone() throws {
        defer { WindowPlacementStore.startForTest(after: nil) }
        config.defaultWorkspaceLayout = .scrolling
        let data = WindowPlacementSnapshot.encode(placements, layouts: current.layouts, bootSession: 1)
        let snapshot = try #require(WindowPlacementSnapshot(data: data))
        WindowPlacementStore.startForTest(after: snapshot)
        WindowPlacementStore.restoreWorkspaceLayoutsOfPreviousRun()
        assertEquals(Workspace.get(byName: "T").workspaceLayout, .tiling)
    }

    @Test func testDebugAndReleaseKeepTheirOwnPlacements() {
        defer { remove() }
        start().persistIfChanged(current)
        let debugLocation = WindowPlacementFile.Location(folder: folder, caches: root.appending(path: "DebugCaches"), appId: "debug")
        let debug = WindowPlacementFile(debugLocation, bootSession: 1)
        #expect(debug.previousRun == nil)
        debug.persistIfChanged(.init(placements: [placements[0]], trees: [], layouts: []))
        assertEquals(WindowPlacementFile(debugLocation, bootSession: 1).previousRun?.all, [placements[0]])
        assertEquals(start().previousRun?.all, placements)
    }
}

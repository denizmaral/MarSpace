@testable import AppBundle
import Common
import Foundation
import Testing

struct WindowPlacementStoreTest {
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
    private var saved: URL { folder.url.appending(path: "window-placement.bin") }
    private func remove() { try? FileManager.default.removeItem(at: root) }

    private func start(bootSession: UInt64 = 1) -> WindowPlacementFile {
        WindowPlacementFile(folder: folder, caches: caches, bootSession: bootSession, appId: stableAeroSpaceAppId)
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

    @Test func testTheFirstSuccessfulWriteRetiresTheCache() throws {
        defer { remove() }
        try saveInCaches()
        #expect(start(bootSession: 2).previousRun == nil)
        let file = start()
        assertEquals(file.previousRun?.all, placements)
        assertEquals(file.previousRun?.trees, current.trees)
        try Data().write(to: folder.url) // The folder can't be made
        #expect(throws: (any Error).self) { try file.persistIfChanged(current) }
        assertEquals(try WindowPlacementSnapshot(data: Data(contentsOf: old))?.all, placements)
        try FileManager.default.removeItem(at: folder.url)
        try file.persistIfChanged(current)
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
        let file = start()
        let before = WindowPlacementFile.Contents(placements: placements, trees: [], layouts: [])
        try file.persistIfChanged(before)
        let aside = root.appending(path: "aside")
        try FileManager.default.moveItem(at: saved, to: aside)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try file.persistIfChanged(current) }
        assertEquals(file.lastPersisted, before)
        try FileManager.default.removeItem(at: saved)
        try FileManager.default.moveItem(at: aside, to: saved)
        try file.persistIfChanged(current)
        assertEquals(start().previousRun?.trees, current.trees)
    }

    @Test func testAnUnchangedLayoutIsWrittenAgainOnlyIfTheFileIsGone() throws {
        defer { remove() }
        let file = start()
        try file.persistIfChanged(current)
        let number = try #require(FileManager.default.attributesOfItem(atPath: saved.path)[.systemFileNumber] as? NSNumber)
        try file.persistIfChanged(current)
        assertEquals(try FileManager.default.attributesOfItem(atPath: saved.path)[.systemFileNumber] as? NSNumber, number)
        try FileManager.default.removeItem(at: saved)
        try file.persistIfChanged(current)
        let snapshot = try #require(start().previousRun)
        assertEquals(snapshot.all, placements)
        assertEquals(snapshot.trees, current.trees)
        assertEquals(snapshot.workspaceLayouts, current.layouts)
    }

    @Test func testWhileTheScreenIsLockedTheLastKnownPlacementSurvives() throws {
        defer { remove() }
        let file = start()
        try file.persistIfChanged(nil)
        #expect(!FileManager.default.fileExists(atPath: saved.path))
        try file.persistIfChanged(current)
        try FileManager.default.removeItem(at: saved)
        try file.persistIfChanged(nil)
        let next = start()
        assertEquals(next.previousRun?.trees, current.trees)
        try FileManager.default.removeItem(at: saved)
        try next.persistIfChanged(nil) // No window seen yet since the restart
        assertEquals(start().previousRun?.trees, current.trees)
    }

    @Test func testDebugAndReleaseKeepTheirOwnPlacements() throws {
        defer { remove() }
        try start().persistIfChanged(current)
        let debug = WindowPlacementFile(folder: folder, caches: root.appending(path: "DebugCaches"), bootSession: 1, appId: "debug")
        #expect(debug.previousRun == nil)
        try debug.persistIfChanged(.init(placements: [placements[0]], trees: [], layouts: []))
        assertEquals(start().previousRun?.all, placements)
    }
}

@testable import AppBundle
import AppKit
import Common
import Synchronization
import Testing

/// macOS reports every move and resize of a window, the ones of MarSpace too. Those cost nothing more: every frame was
/// written twice, and each report asked for a session (see `Window.followReport(_:at:)`)
@MainActor
@Suite(.serializedGlobally)
struct FrameReportTest {
    private let shown: Workspace
    private let windows: [TestWindow]
    /// Tiles of the workspace that is shown, side by side
    private var left: TestWindow { windows[0] }
    private var right: TestWindow { windows[1] }

    init() async throws {
        setUpWorkspacesForTests()
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        let (shown, other) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        self.shown = shown
        windows = [1, 2].map { TestWindow.new(id: $0, parent: shown.rootTilingContainer) } +
            [3, 4, 5].map { TestWindow.new(id: $0, parent: other.rootTilingContainer) }
        // A window that was never shown has no frame yet
        try await run("workspace b")
        try await run("workspace a")
        #expect(left.focusWindow())
        left.nativeFocus()
        for window in windows { _ = window.takeFrameReportsForTest() }
    }

    private var sent: Int { windows.map(\.sentFrames.count).reduce(0, +) }

    /// - Returns: whether it asked for a refresh session, or began a drag (the window)
    @discardableResult
    private func report(_ frame: Rect?, of window: TestWindow) async throws -> (session: Bool, dragged: Window?) {
        let before = completeRefreshSessionsAskedForInTests.count
        var dragged: Window? = nil
        try await followFrameReport(of: window, pid: nil, at: frame, .ax(kAXMovedNotification)) { dragged = $0 }
        return (completeRefreshSessionsAskedForInTests.count > before, dragged)
    }

    private struct Cost: Equatable {
        /// The frames that the windows got, all in all
        var frames = 0
        /// The sessions that the reports asked for
        var sessions = 0
        var reports = 0
    }

    /// What `body` costs until macOS has nothing more to report. The reports of a burst are one session, like in `SessionQueue`
    private func cost(_ body: () async throws -> Void) async throws -> Cost {
        let before = sent
        var cost = Cost()
        try await body()
        while cost.sessions < 5 {
            var isSessionAskedFor = false
            for window in windows {
                for frame in window.takeFrameReportsForTest() {
                    cost.reports += 1
                    if try await report(frame, of: window).session { isSessionAskedFor = true }
                }
            }
            if !isSessionAskedFor { break }
            cost.sessions += 1
            try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        }
        cost.frames = sent - before
        return cost
    }

    private func run(_ command: String) async throws {
        _ = try await runLightSession(.hotkeyBinding, .forceRun) { await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin) }
    }

    @Test func anOwnFrameIsSentOnce() async throws {
        try await assertEquals(cost { try await run("workspace b") }, Cost(frames: 5, sessions: 0, reports: 5))
        try await assertEquals(cost { try await run("workspace a") }, Cost(frames: 5, sessions: 0, reports: 5))
        try await assertEquals(cost { try await run("move right") }, Cost(frames: 2, sessions: 0, reports: 2))
        try await assertEquals(cost { try await run("resize width +50") }, Cost(frames: 2, sessions: 0, reports: 2))
    }

    /// The windows of the app are sent their frames again: macOS may have moved them without a report
    @Test func anActivationSendsTheFramesOnceMore() async throws {
        let tile = try #require(left.axRectForTest)
        left.axRectForTest = Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 300)
        let cost = try await cost {
            for window in windows { window.invalidateSentFrame() } // MacWindow.invalidateSentFrames(pid:)
            try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        }
        assertEquals(cost, Cost(frames: 5, sessions: 0, reports: 1))
        assertEquals(left.axRectForTest, tile)
    }

    @Test(arguments: [CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -200)])
    func aMoveBySomebodyElseIsTakenBack(_ by: CGVector) async throws {
        let tile = try #require(left.axRectForTest)
        let moved = Rect(topLeftX: tile.minX + by.dx, topLeftY: tile.minY + by.dy, width: tile.width, height: tile.height)
        left.axRectForTest = moved
        let before = sent
        try await #expect(report(moved, of: left).session)
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(sent - before, 1)
        assertEquals(left.axRectForTest, tile)
    }

    @Test func aResizeBySomebodyElseIsTakenBack() async throws {
        let tile = try #require(right.axRectForTest)
        right.axRectForTest = Rect(topLeftX: tile.minX, topLeftY: tile.minY, width: tile.width - 40, height: tile.height)
        try await #expect(report(right.axRectForTest, of: right).session)
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(right.axRectForTest, tile)
    }

    /// The app and the window server round a frame differently
    @Test func aPartOfAPointIsNoMove() async throws {
        let tile = try #require(left.axRectForTest)
        try await #expect(!report(Rect(topLeftX: tile.minX + 0.5, topLeftY: tile.minY, width: tile.width - 0.5, height: tile.height), of: left).session)
    }

    /// A step of a slide isn't read back: the app only tells that it's done
    @Test func aMoveAfterAFrameThatIsNotReadBackIsNoticed() async throws {
        let tile = try #require(left.axRectForTest)
        left.setAxFrame(CGPoint(x: tile.minX + 100, y: tile.minY), nil, readBack: false)
        let own = try #require(left.takeFrameReportsForTest().last)
        try await #expect(!report(own, of: left).session)
        try await #expect(report(tile, of: left).session)
    }

    /// The user took the window after it was moved and before it was read back: that's not what the window made of the frame
    @Test func aMoveBeforeTheFrameIsReadBackIsNoticed() async throws {
        left.heldReadBacksForTest = []
        try await run("resize width +50")
        let own = try #require(left.axRectForTest)
        let moved = Rect(topLeftX: own.minX + 30, topLeftY: own.minY, width: own.width, height: own.height)
        left.heldReadBacksForTest = left.heldReadBacksForTest?.map { held in
            guard case .readBack(_, let fitted, let floating) = held.result else { return held }
            return (.readBack(moved, fitted, floating: floating), held.generation)
        }
        left.deliverReadBacksForTest()
        try await #expect(report(moved, of: left).session)
    }

    @Test func anAppThatDoesNotTellWhereItsWindowIsGetsTheFrameAgain() async throws {
        let before = sent
        try await #expect(report(nil, of: left).session)
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(sent - before, 1)
    }

    /// Terminal takes whole lines and characters: it's never as big as its tile, and it's centered on it
    @Test func aWindowThatRoundsIsSentItsFrameOnce() async throws {
        config.gaps.inner = .init(vertical: 20, horizontal: 20)
        left.characterGridForTest = CGSize(width: 7, height: 14)
        let first = try await cost { try await run("resize width +50") }
        assertEquals(first.sessions, 0)
        #expect(first.reports > 0)
        assertNotEquals(left.axRectForTest?.size, left.lastAppliedLayoutPhysicalRect?.size)
        // The tile is known now
        try await assertEquals(cost { try await run("workspace b") }, Cost(frames: 5, sessions: 0, reports: 5))
        try await assertEquals(cost { try await run("workspace a") }, Cost(frames: 5, sessions: 0, reports: 5))
    }

    /// App Store is at least 1000 wide: far more than its tile
    @Test func aWindowThatRefusesItsTileIsSentItsFrameOnce() async throws {
        left.minimumSizeForTest = CGSize(width: 1000, height: 0)
        let first = try await cost { try await run("resize width -50") }
        assertEquals(first.sessions, 0)
        assertEquals(left.axRectForTest?.width, 1000)
    }

    /// A floating window is placed by the size that its app makes of it: around the same middle
    @Test func aFloatingWindowThatRoundsIsSentItsFrameOnce() async throws {
        left.characterGridForTest = CGSize(width: 70, height: 140)
        let screen = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let asked = FloatingFrame(Rect(topLeftX: 400, topLeftY: 300, width: 500, height: 400), on: screen)
        left.bindAsFloatingWindow(to: shown)
        left.setFloatingFrame(asked)
        let frame = try #require(left.axRectForTest)
        assertNotEquals(frame.topLeftCorner, asked.rect.topLeftCorner)
        try await #expect(!report(frame, of: left).session)
        try await #expect(report(asked.rect, of: left).session)
    }

    @Test func aDragDuringTheReportsOfOwnFramesIsADrag() async throws {
        try await run("resize width +50")
        let own = try #require(left.takeFrameReportsForTest().last)
        isLeftMouseButtonDownForTest.store(true, ordering: .relaxed)
        let first = try await report(own, of: left) // The user holds it, and it's still where MarSpace put it
        #expect(!first.session && first.dragged == nil)

        let dragged = Rect(topLeftX: own.minX + 30, topLeftY: own.minY + 10, width: own.width, height: own.height)
        left.axRectForTest = dragged
        let second = try await report(dragged, of: left)
        #expect(!second.session && second.dragged === left)

        // Back where it was, and let go of: the tile is sent all the same, the drag may have ended a little beside it
        isLeftMouseButtonDownForTest.store(false, ordering: .relaxed)
        try await #expect(report(own, of: left).session)
        let before = left.sentFrames.count
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(left.sentFrames.count, before + 1)
    }

    /// The reports of the first switch come when the frames of the second one are on their way
    @Test func twoQuickSwitchesSendEveryFrameOnce() async throws {
        let before = sent
        try await run("workspace b")
        let late = windows.map { ($0, $0.takeFrameReportsForTest()) }
        #expect(late.allSatisfy { $0.1.count == 1 })
        for window in windows { window.isBusyForTest = true }
        let cost = try await cost {
            try await run("workspace a")
            for (window, frames) in late {
                for frame in frames {
                    let isFollowed = try await report(frame, of: window).session
                    #expect(!isFollowed)
                }
            }
            try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in } // The one after a command
            for window in windows { window.isBusyForTest = false }
        }
        assertEquals(cost, Cost(frames: 5, sessions: 0, reports: 5))
        assertEquals(sent - before, 10)
    }

    /// The write ran into the timeout of macOS, and the app does it later all the same
    @Test func anAppThatHungReportsItsFrameLate() async throws {
        let tile = try #require(right.axRectForTest)
        right.isBusyForTest = true
        try await run("resize width +50")
        right.frameTimesOutForTest() // It's forgotten: the next layout sends it again
        let before = right.sentFrames.count
        let cost = try await cost { right.isBusyForTest = false }
        assertEquals(cost.sessions, 1)
        assertEquals(right.sentFrames.count, before + 2) // The late one, and the one of the session that it asked for
        assertNotEquals(right.axRectForTest, tile)
        assertEquals(right.axRectForTest, right.lastAppliedLayoutPhysicalRect)
    }

    /// The app does what it was asked before it hung, after the frame that was sent since: that one is on its way until it's answered
    @Test func aFrameThatFailedDoesNotForgetTheNextOne() async throws {
        right.isBusyForTest = true
        try await assertEquals(cost { try await run("resize width +50") }, Cost(frames: 1, sessions: 0, reports: 1)) // The window next to it
        let failed = try #require(right.generationOnItsWayForTest)
        try await run("resize width +50")
        let next = right.generationOnItsWayForTest
        assertNotEquals(next, failed)
        right.frameJobDidEnd(.notApplied, generation: failed)
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        assertEquals(right.generationOnItsWayForTest, next)
        let before = right.sentFrames.count
        right.isBusyForTest = false
        assertEquals(right.sentFrames.count, before + 1)
        try await assertEquals(cost {}, Cost(frames: 0, sessions: 0, reports: 2))
    }

    /// It was put off for a frame that never came: somebody may have moved the window. Also if that frame was replaced by another one, which failed
    @Test(arguments: [false, true])
    func aReportBeforeAFrameThatFailsIsFollowedThen(isSentAgain: Bool) async throws {
        let moved = Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 300)
        right.isBusyForTest = true
        try await run("resize width +50")
        try await #expect(!report(moved, of: right).session)
        if isSentAgain { try await run("resize width +50") }
        completeRefreshSessionsAskedForInTests = []
        completeRefreshScopesAskedForInTests = []
        right.frameTimesOutForTest()
        assertEquals(completeRefreshSessionsAskedForInTests.count, 1)
        assertEquals(completeRefreshScopesAskedForInTests, [.app(right.app.pid)])

        // Nothing was reported since: nobody asks for a session
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in }
        right.frameTimesOutForTest()
        assertEquals(completeRefreshSessionsAskedForInTests.count, 1)
    }

    /// The frame arrived, and replaced what was reported
    @Test func aReportBeforeAFrameThatArrivesIsOver() async throws {
        right.isBusyForTest = true
        try await run("resize width +50")
        try await #expect(!report(Rect(topLeftX: 100, topLeftY: 100, width: 300, height: 300), of: right).session)
        let before = completeRefreshSessionsAskedForInTests.count
        right.isBusyForTest = false
        right.isBusyForTest = true
        try await run("resize width +50") // Not a report of this one
        right.frameTimesOutForTest()
        assertEquals(completeRefreshSessionsAskedForInTests.count, before + 1) // The one after the command
    }

    /// A step of a slide replaces the place, `layout floating` the size. Somebody else changed the other half: it stays, so it's followed right away
    @Test func aFrameOnItsWayReplacesOnlyWhatItSets() async throws {
        let own = try #require(left.axRectForTest)
        let elsewhere = own.topLeftCorner + CGPoint(x: 300, y: 0)
        let moved = Rect(topLeft: elsewhere, size: own.size)
        let resized = Rect(topLeft: own.topLeftCorner, size: CGSize(width: 300, height: 300))
        left.isBusyForTest = true
        left.setAxFrame(own.topLeftCorner + CGPoint(x: 100, y: 0), nil, readBack: false)
        try await #expect(!report(moved, of: left).session)
        try await #expect(report(resized, of: left).session)
        left.setAxFrame(nil, CGSize(width: 500, height: 500))
        try await #expect(!report(Rect(topLeft: left.observedFrame.orDie().topLeftCorner, size: resized.size), of: left).session)
        try await #expect(report(moved, of: left).session)
        left.setAxFrame(nil, CGSize(width: 500, height: 500))
        try await #expect(report(nil, of: left).session) // The app didn't tell where it is
    }
}

@testable import AppBundle
import Common
import CoreGraphics
import Testing

/// `macos-native-fullscreen` and `macos-native-minimize` only ask. The window keeps its place until macOS says that it's in the state
@MainActor
@Suite(.serializedGlobally)
struct NativeStateCommandsTest {
    private let workspace: Workspace
    private var root: TilingContainer { workspace.rootTilingContainer }
    private let floatingFrame = Rect(topLeftX: 200, topLeftY: 150, width: 600, height: 400)

    init() {
        setUpWorkspacesForTests()
        config.automaticallyUnhideMacosHiddenApps = true // The hidden app check needs MacApp
        workspace = Workspace.get(byName: "a")
        #expect(workspace.focusWorkspace())
    }

    /// Like a shortcut: a whole session
    private func run(_ command: String) async throws {
        try await runLightSession(.hotkeyBinding, .forceRun) {
            assertEquals(await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 0)
        }
    }
    private func session(_ whatTheAppsTell: () -> Void = {}) async throws {
        try await heavySteps(.everything, missed: MissedChanges.notCollected) { _ in whatTheAppsTell() }
    }

    /// Three tiles, the one in the middle has the focus, in macOS too
    private func threeTiles() async throws -> TestWindow {
        let windows = (1 ... 3).map { TestWindow.new(id: OpaqueWindowId($0), parent: root) }
        windows[1].nativeFocus()
        #expect(windows[1].focusWindow())
        try await session()
        return windows[1]
    }

    private func floatingWindow() async throws -> TestWindow {
        TestWindow.new(id: 1, parent: root)
        let window = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, rect: floatingFrame)
        window.nativeFocus()
        #expect(window.focusWindow())
        try await session()
        return window
    }

    private let allTiles: LayoutDescription = .h_tiles([.window(1), .window(2), .window(3)])

    // MARK: The place

    /// It was put into the container of the state at once, and never got a tile again
    @Test(arguments: ["macos-native-fullscreen", "macos-native-minimize"])
    func aWindowWhoseAppRefusesKeepsItsTile(_ command: String) async throws {
        let window = try await threeTiles()
        window.nativeStateForTest = .refused
        try await run(command)
        for _ in 1 ... 10 { try await session() }
        assertEquals(window.nativeStateRequestsForTest.count, 1)
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(window.layoutReason, .standard)
        assertEquals(globalFocus.windowOrNil, window)
    }

    @Test func aWindowKeepsItsTileUntilItIsFullscreenAndComesBackToIt() async throws {
        let window = try await threeTiles()
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        try await session()
        assertEquals(root.layoutDescription, allTiles)

        window.answerNativeStateRequestsForTest()
        assertEquals(root.layoutDescription, allTiles)
        try await session()
        #expect(window.parent === workspace.macOsNativeFullscreenWindowsContainer)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(3)]))

        try await run("macos-native-fullscreen off")
        try await session()
        #expect(window.parent === workspace.macOsNativeFullscreenWindowsContainer) // Not answered yet
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(window.nativeStateRequestsForTest, [.fullscreen(true), .fullscreen(false)])
    }

    /// macOS says it half a second after the app has answered
    @Test func aWindowKeepsItsTileUntilItIsInTheDock() async throws {
        let window = try await threeTiles()
        window.nativeStateForTest = .later
        try await run("macos-native-minimize")
        try await session()
        assertEquals(root.layoutDescription, allTiles)

        window.isMacosMinimizedForTest = true
        try await session()
        #expect(window.parent === macosMinimizedWindowsContainer)
        window.isMacosMinimizedForTest = false
        try await session()
        assertEquals(root.layoutDescription, allTiles)
    }

    /// Also on a workspace that isn't shown: its windows are checked every 5 seconds only
    @Test func theAnswerAsksForASessionOfTheAppThatChecksTheWindow() async throws {
        let window = try await threeTiles()
        try await run("workspace other")
        try await session()
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen --window-id 2 on")
        #expect(!window.isNativeStateCheckRequested)
        completeRefreshScopesAskedForInTests = []
        window.answerNativeStateRequestsForTest()
        assertEquals(completeRefreshScopesAskedForInTests, [.app(window.app.pid)])
        #expect(window.isNativeStateCheckRequested)
        try await session()
        #expect(window.parent === workspace.macOsNativeFullscreenWindowsContainer)
    }

    /// The app was busy, and the window is gone or somewhere else by the time that it answers
    @Test(arguments: ["closed", "moved"])
    func whatHappensMeanwhileCounts(_ what: String) async throws {
        let window = try await threeTiles()
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        if what == "closed" { window.closeForTest() } else { try await run("move-node-to-workspace --window-id 2 other") }
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(3)]))
        let expected = what == "closed" ? nil : Workspace.get(byName: "other").macOsNativeFullscreenWindowsContainer
        #expect(window.parent === expected)
    }

    // MARK: The frames

    /// It would arrive while macOS animates the window
    @Test func aTileGetsNoFrameBeforeTheAnswerAndTheNewestOneAfterIt() async throws {
        let window = try await threeTiles()
        window.nativeStateForTest = .refused
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        let sent = window.sentFrames.count
        try await run("resize width +100")
        try await run("resize width +100")
        assertEquals(window.sentFrames.count, sent)
        #expect(window.axRectForTest?.width != window.lastAppliedLayoutPhysicalRect?.width)

        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(window.sentFrames.count, sent + 1)
        assertEquals(window.axRectForTest?.width, window.lastAppliedLayoutPhysicalRect?.width)
    }

    /// Its workspace is left before the app answers: the way to the corner is refused too
    @Test(arguments: [true, false])
    func aWindowWhoseWorkspaceIsLeftMeanwhileGoesToTheCornerAfterTheAnswer(isTile: Bool) async throws {
        let window = isTile ? try await threeTiles() : try await floatingWindow()
        window.nativeStateForTest = .refused
        window.holdsNativeStateRequestsForTest = true
        let shown = window.axRectForTest
        try await run("macos-native-fullscreen")
        try await run("workspace other")
        assertEquals(window.axRectForTest, shown)
        window.answerNativeStateRequestsForTest()
        try await session()
        let screen = workspace.workspaceMonitorInfo.visibleRect
        #expect((window.axRectForTest?.topLeftX).map { $0 >= screen.maxX - 1 } == true)
        try await run("workspace a")
        assertEquals(window.axRectForTest, shown)
    }

    /// No layout has the frame of a floating window
    @Test func aFloatingWindowGetsItsFrameWhenTheAppRefuses() async throws {
        let window = try await floatingWindow()
        window.nativeStateForTest = .refused
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        try await run("move right")
        try await run("move right")
        assertEquals(window.axRectForTest, floatingFrame)
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(window.axRectForTest?.topLeftCorner, floatingFrame.topLeftCorner + CGPoint(x: 2 * CGFloat(Action.step), y: 0))
        assertEquals(window.floatingFrameToApply, nil)
    }

    @Test func aFloatingWindowThatGoesFullscreenGetsItsFrameWhenItIsBack() async throws {
        let window = try await floatingWindow()
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        try await run("move right")
        window.answerNativeStateRequestsForTest()
        try await session()
        try await session()
        assertEquals(window.axRectForTest, floatingFrame)
        try await run("macos-native-fullscreen off")
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(window.axRectForTest?.topLeftCorner, floatingFrame.topLeftCorner + CGPoint(x: CGFloat(Action.step), y: 0))
    }

    /// The way out of the corner is a place without a size, and the window is in the corner until the app has answered. It would have been its place from then on
    @Test(arguments: [TestWindow.NativeStateForTest.atOnce, .refused])
    func aFloatingWindowIsWhereItWasAfterItsWorkspaceWasShownAndHiddenBeforeTheAnswer(_ outcome: TestWindow.NativeStateForTest) async throws {
        let window = try await floatingWindow()
        window.nativeStateForTest = outcome
        window.holdsNativeStateRequestsForTest = true
        try await run("workspace other")
        let corner = try #require(window.axRectForTest)
        #expect(corner != floatingFrame)
        try await run("macos-native-fullscreen --window-id 2 on")
        try await run("workspace a")
        assertEquals(window.floatingFrameWhenShown, floatingFrame)
        try await run("workspace other")
        assertEquals(window.floatingFrameWhenShown, floatingFrame)
        try await run("workspace a")
        assertEquals(window.axRectForTest, corner)

        window.answerNativeStateRequestsForTest()
        try await session()
        if outcome == .atOnce {
            try await run("macos-native-fullscreen --window-id 2 off")
            window.answerNativeStateRequestsForTest()
            try await session()
        }
        assertEquals(window.axRectForTest, floatingFrame)
    }

    @Test func aFloatingWindowThatIsBackWhileItsWorkspaceIsHiddenIsWhereItWasWhenItIsShown() async throws {
        let window = try await floatingWindow()
        window.holdsNativeStateRequestsForTest = true
        try await run("workspace other")
        try await run("macos-native-fullscreen --window-id 2 on")
        try await run("workspace a")
        window.answerNativeStateRequestsForTest()
        try await session()
        try await run("workspace other")
        try await run("macos-native-fullscreen --window-id 2 off")
        window.answerNativeStateRequestsForTest()
        try await session()
        #expect(window.axRectForTest != floatingFrame)
        try await run("workspace a")
        assertEquals(window.axRectForTest, floatingFrame)
    }

    /// `unhideFromCorner` hands the waiting frame out itself, without a layout, e.g. when MarSpace is turned off
    @Test func aFrameThatWaitsIsNotUsedUpBeforeTheAnswer() async throws {
        let window = try await floatingWindow()
        window.nativeStateForTest = .refused
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        try await run("move right")
        let waiting = try #require(window.floatingFrameToApply)
        #expect(window.applyFloatingFrame())
        assertEquals(window.floatingFrameToApply, waiting)
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(window.axRectForTest, waiting.rect)
    }

    /// MarSpace quits while the app is asked
    @Test func aFloatingWindowIsLeftAtTheFrameThatWaits() async throws {
        let window = try await floatingWindow()
        window.holdsNativeStateRequestsForTest = true
        try await run("workspace other")
        try await run("macos-native-fullscreen --window-id 2 on")
        try await run("workspace a")
        _ = leaveOnTheScreen([window])
        assertEquals(window.axRectForTest, floatingFrame)
    }

    /// `layout floating` asks for a size only
    @Test(arguments: [false, true])
    func aSizeAndAPlaceThatWaitAreOneFrame(isSizeFirst: Bool) async throws {
        let window = try await floatingWindow()
        window.nativeStateForTest = .refused
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-fullscreen")
        if isSizeFirst { window.placeFloating(nil, CGSize(width: 500, height: 300)) }
        window.placeFloating(CGPoint(x: 300, y: 200), nil)
        if !isSizeFirst { window.placeFloating(nil, CGSize(width: 500, height: 300)) }
        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(window.axRectForTest, Rect(topLeftX: 300, topLeftY: 200, width: 500, height: 300))
    }

    /// The app was busy: no layout sends the frame of a floating window again
    @Test func aFloatingFrameThatFailedIsSentAgainOnce() async throws {
        let window = try await floatingWindow()
        window.isBusyForTest = true
        try await run("move right")
        window.frameTimesOutForTest()
        #expect(window.floatingFrameToApply != nil)
        try await session()
        assertEquals(window.floatingFrameToApply, nil)
        window.frameTimesOutForTest()
        assertEquals(window.floatingFrameToApply, nil) // It may be a window that can't be moved
    }

    @Test func aFloatingFrameThatFailedDoesNotReplaceANewerOne() async throws {
        let window = try await floatingWindow()
        window.isBusyForTest = true
        try await run("move right")
        let newer = FloatingFrame(Rect(topLeftX: 10, topLeftY: 20, width: 600, height: 400), on: workspace.workspaceMonitorInfo.visibleRect)
        window.floatingFrameToApply = newer
        window.frameTimesOutForTest()
        assertEquals(window.floatingFrameToApply, newer)
    }

    /// The user moves the window after the frame has failed: the frame isn't given to it afterwards, it's there before
    @Test func aFloatingFrameThatFailedAsksForTheSessionThatSendsItAgain() async throws {
        let window = try await floatingWindow()
        window.isBusyForTest = true
        try await run("move right")
        completeRefreshScopesAskedForInTests = []
        window.frameTimesOutForTest()
        assertEquals(completeRefreshScopesAskedForInTests, [.app(window.app.pid)])
        window.isBusyForTest = false
        try await session()
        let there = try #require(window.axRectForTest)
        assertEquals(there.topLeftCorner, floatingFrame.topLeftCorner + CGPoint(x: CGFloat(Action.step), y: 0))

        completeRefreshScopesAskedForInTests = []
        window.isBusyForTest = true
        try await run("move right")
        window.frameTimesOutForTest()
        try await session()
        completeRefreshScopesAskedForInTests = []
        window.frameTimesOutForTest() // The second time: it stays where it is
        assertEquals(completeRefreshScopesAskedForInTests, [])
    }

    /// `fullscreen` gives a floating window a frame once, and no layout has it
    @Test(arguments: ["asked for a macOS state", "busy"])
    func aFloatingWindowThatFillsTheScreenGetsItsFrameLater(_ what: String) async throws {
        let window = try await floatingWindow()
        window.nativeStateForTest = .refused
        if what == "busy" {
            window.isBusyForTest = true
            try await run("fullscreen")
            window.frameTimesOutForTest()
            window.isBusyForTest = false
            window.axRectForTest = floatingFrame // The app didn't do it later either
        } else {
            window.holdsNativeStateRequestsForTest = true
            try await run("macos-native-fullscreen")
            try await run("fullscreen")
            assertEquals(window.axRectForTest, floatingFrame)
            window.answerNativeStateRequestsForTest()
        }
        try await session()
        assertEquals(window.axRectForTest, workspace.workspaceMonitorInfo.visibleRect)
        window.axRectForTest = floatingFrame // The user moves it back
        _ = window.followReport(.ax("test"), at: floatingFrame)
        try await session()
        assertEquals(window.axRectForTest, floatingFrame) // Once
    }

    // MARK: The focus

    /// macOS gives the focus to the next window of the app, wherever it is: on another workspace it waits in the corner, and the keys went there
    @Test func theFocusStaysOnTheWorkspaceWhenAWindowIsMinimized() async throws {
        let window = try await threeTiles()
        let other = TestWindow.new(id: 4, parent: Workspace.get(byName: "other").rootTilingContainer)
        window.nativeStateForTest = .later
        try await run("macos-native-minimize")
        try await session()

        window.isMacosMinimizedForTest = true
        window.isNativeStateCheckRequested = true // `refreshObs`
        other.landNativeFocusForTest()
        try await session()
        assertEquals(globalFocus.workspace, workspace)
        #expect(globalFocus.windowOrNil != nil)
        #expect(TestApp.shared.focusedWindow === globalFocus.windowOrNil)
    }

    /// They left the workspace within the half second that macOS takes, for a window of the same app: it pulled them back
    @Test func theUserStaysOnTheWorkspaceThatTheyWentToMeanwhile() async throws {
        let window = try await threeTiles()
        let other = TestWindow.new(id: 4, parent: Workspace.get(byName: "other").rootTilingContainer)
        window.nativeStateForTest = .later
        try await run("macos-native-minimize")
        try await run("workspace other")
        assertEquals(globalFocus.windowOrNil, other)

        window.isMacosMinimizedForTest = true
        window.isNativeStateCheckRequested = true // `refreshObs`
        try await session()
        #expect(window.parent === macosMinimizedWindowsContainer)
        assertEquals(globalFocus.windowOrNil, other)
        #expect(TestApp.shared.focusedWindow === other)
    }

    // MARK: Back from the Dock

    /// Minimized by the user, one after the other. macOS says so at once
    private func minimize(_ windows: TestWindow...) async throws {
        for window in windows {
            window.isMacosMinimizedForTest = true
            window.isNativeStateCheckRequested = true // `refreshObs`
            try await session()
        }
    }

    @Test func theWindowComesBackToItsTileAndGetsTheFocus() async throws {
        let window = try await threeTiles()
        try await minimize(window)
        let next = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        next.landNativeFocusForTest()
        #expect(next.focusWindow())
        window.holdsNativeStateRequestsForTest = true
        try await run("macos-native-unminimize")
        assertEquals(window.nativeStateRequestsForTest, [.minimized(false)])
        try await session()
        #expect(window.parent === macosMinimizedWindowsContainer) // Not answered yet
        assertEquals(globalFocus.windowOrNil, next)

        window.answerNativeStateRequestsForTest()
        try await session()
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(globalFocus.windowOrNil, window)
        #expect(TestApp.shared.focusedWindow === window)
    }

    @Test func theOneThatWasMinimizedLastComesBackFirst() async throws {
        let middle = try await threeTiles()
        let first = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        try await minimize(middle, first)
        try await run("macos-native-unminimize")
        try await session()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(3)]))
        try await run("macos-native-unminimize")
        try await session()
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(globalFocus.windowOrNil, middle)
    }

    /// The first one is still on its way, or its app refused
    @Test func pressedAgainTheShortcutAsksForTheNextOne() async throws {
        let middle = try await threeTiles()
        let first = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        try await minimize(middle, first)
        first.nativeStateForTest = .refused
        for _ in 1 ... 2 {
            try await run("macos-native-unminimize")
            try await session()
        }
        assertEquals([first, middle].map(\.nativeStateRequestsForTest.count), [1, 1])
        assertEquals(root.layoutDescription, .h_tiles([.window(2), .window(3)]))
        try await run("macos-native-unminimize") // Nothing else is left: it's asked again
        assertEquals(first.nativeStateRequestsForTest.count, 2)

        // Back by a click in the Dock and minimized again: the last one, as if nothing had been asked
        first.isMacosMinimizedForTest = false
        try await session()
        try await minimize(first, middle)
        try await run("macos-native-unminimize")
        try await run("macos-native-unminimize")
        assertEquals([first, middle].map(\.nativeStateRequestsForTest.count), [3, 2])
    }

    /// Whatever the order is in which they were minimized
    @Test func ofTwoThatAreBackAtOnceTheOneThatWasAskedForLastGetsTheFocus() async throws {
        let middle = try await threeTiles()
        let first = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        try await minimize(middle, first)
        for window in [middle, first] { window.holdsNativeStateRequestsForTest = true }
        try await run("macos-native-unminimize")
        try await run("macos-native-unminimize")
        for window in [middle, first] { window.answerNativeStateRequestsForTest() }
        try await session()
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(globalFocus.windowOrNil, middle)
        #expect(TestApp.shared.focusedWindow === middle)
    }

    @Test func windowsWhoseAppsRefuseAreAskedInTurn() async throws {
        let middle = try await threeTiles()
        let first = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        try await minimize(middle, first)
        for window in [middle, first] { window.nativeStateForTest = .refused }
        for expected in [[1, 0], [1, 1], [2, 1], [2, 2]] {
            try await run("macos-native-unminimize")
            try await session()
            assertEquals([first, middle].map(\.nativeStateRequestsForTest.count), expected)
        }
    }

    @Test func theWindowComesToTheWorkspaceThatTheUserIsOn() async throws {
        let window = try await threeTiles()
        try await minimize(window)
        try await run("workspace other")
        try await run("macos-native-unminimize")
        try await session()
        assertEquals(window.nodeWorkspace?.name, "other")
        assertEquals(globalFocus.windowOrNil, window)
    }

    /// Only the one that was asked for: a click in the Dock lets macOS choose
    @Test func aWindowThatComesBackByItselfMovesNoFocus() async throws {
        let window = try await threeTiles()
        try await minimize(window)
        let next = try #require(root.allLeafWindowsRecursive.first as? TestWindow)
        next.landNativeFocusForTest()
        #expect(next.focusWindow())
        window.isMacosMinimizedForTest = false
        try await session()
        assertEquals(root.layoutDescription, allTiles)
        assertEquals(globalFocus.windowOrNil, next)
    }

    @Test func withoutAMinimizedWindowTheCommandFails() async throws {
        _ = try await threeTiles()
        let result = await parseCommand("macos-native-unminimize").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No window is minimized"])
    }

    /// An app opens with three windows, and one of them is in the Dock already: it never had the focus
    @Test func aWindowThatIsFoundInTheDockMovesNoFocus() async throws {
        let focused = TestWindow.new(id: 1, parent: root)
        focused.landNativeFocusForTest()
        try await session {
            TestWindow.new(id: 2, parent: root).markAsMostRecentChild() // Like a new window
            TestWindow.new(id: 3, parent: root).isMacosMinimizedForTest = true
        }
        assertEquals(macosMinimizedWindowsContainer.children.count, 1)
        assertEquals(globalFocus.windowOrNil, focused)
        #expect(TestApp.shared.focusedWindow === focused)
    }

    /// The one that macOS chose
    @Test func theNextWindowOfTheAppOnTheWorkspaceGetsTheFocus() async throws {
        let window = try await threeTiles()
        let next = try #require(root.allLeafWindowsRecursive.last as? TestWindow)
        window.isMacosMinimizedForTest = true
        next.landNativeFocusForTest()
        let requests = next.nativeFocusRequestsForTest
        try await session()
        assertEquals(globalFocus.windowOrNil, next)
        assertEquals(next.nativeFocusRequestsForTest, requests) // macOS has it there already
    }

    /// AeroSpace issue #201: Apple Reminders has its focus in a popup. The window that `MacosFocus` remembers is the one before it
    @Test func aPopupKeepsTheFocusOfMacos() async throws {
        let window = try await threeTiles()
        let popup = TestWindow.new(id: 5, parent: macosPopupWindowsContainer)
        window.isMacosMinimizedForTest = true
        popup.landNativeFocusForTest()
        try await session()
        #expect(window.parent === macosMinimizedWindowsContainer)
        #expect(TestApp.shared.focusedWindow === popup)
    }
}

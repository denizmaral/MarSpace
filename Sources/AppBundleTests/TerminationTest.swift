@testable import AppBundle
@testable import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TerminationTest {
    private final class CountingHandler: TerminationHandler {
        @MainActor var count = 0
        @MainActor func beforeTermination() { count += 1 }
    }

    /// Quitting MarSpace in any way (not only with "Quit" in its menu: ⌘Q or the Dock while the window of MarSpace is open,
    /// logging out) puts the windows back on screen, once
    @Test func testEveryWayToQuitRunsTheTerminationHandlerOnce() {
        let handler = CountingHandler()
        let previous = terminationHandler
        terminationHandler = handler
        didRunTerminationHandler = false
        defer {
            terminationHandler = previous
            didRunTerminationHandler = false
        }

        MarSpaceAppDelegate().applicationWillTerminate(Notification(name: .init("test")))
        assertEquals(handler.count, 1)

        // "Quit" in the menu runs it, and then terminates the app
        runTerminationHandlerOnce()
        MarSpaceAppDelegate().applicationWillTerminate(Notification(name: .init("test")))
        assertEquals(handler.count, 1)
    }

    /// The windows are back on the screen before the new version takes its place, and that happens once
    @Test func testTheNewVersionTakesItsPlaceAfterTheWindowsAreBack() async {
        final class Handler: TerminationHandler {
            @MainActor var relaunchesBefore: [Int] = []
            let world: UpdateWorld
            init(_ world: UpdateWorld) { self.world = world }
            @MainActor func beforeTermination() { relaunchesBefore.append(world.relaunches.count) }
        }
        let world = UpdateWorld()
        let handler = Handler(world)
        let previous = terminationHandler
        terminationHandler = handler
        didRunTerminationHandler = false
        defer {
            terminationHandler = previous
            didRunTerminationHandler = false
        }
        let updates = world.updates()
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        updates.install()
        await world.settle()

        runTerminationHandlerOnce(updates)
        runTerminationHandlerOnce(updates)
        assertEquals(handler.relaunchesBefore, [0])
        assertEquals(world.relaunches.count, 1)
    }

    /// The save waits for the last change (a slider that is dragged). A quit in between, e.g. for an update, lost it. The new version reads the settings when it starts
    @Test func testAChangeRightBeforeTheQuitIsThereForTheNextRun() async throws {
        let world = UpdateWorld()
        didRunTerminationHandler = false
        defer { didRunTerminationHandler = false }
        let updates = world.updates()
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        updates.install()
        await world.settle()

        let folder = FileManager.default.temporaryDirectory.appending(path: "TerminationTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SettingsStore(repository: SettingsRepository(directory: folder), applyToEngine: { _ in Issue.record("Applied to an engine that ends") })
        store.update { $0.appearance.gaps.innerHorizontal = 41 }
        var innerGapAtTheRelaunch: Int? = nil
        world.beforeRelaunch = {
            guard case .loaded(let settings) = SettingsRepository(directory: folder).load(repair: false) else { return }
            innerGapAtTheRelaunch = settings.appearance.gaps.innerHorizontal
        }
        runTerminationHandlerOnce(updates, store)
        assertEquals(world.relaunches.count, 1)
        assertEquals(innerGapAtTheRelaunch, 41)
        try await Task.sleep(for: .milliseconds(400)) // Nothing comes after it
    }

    /// The disk is full, or the folder can't be written
    @Test func testAQuitGoesOnWhenTheSettingsCantBeSaved() async throws {
        let world = UpdateWorld()
        didRunTerminationHandler = false
        let message = MessageModel.shared.message
        defer {
            didRunTerminationHandler = false
            MessageModel.shared.message = message
        }
        let updates = world.updates()
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        updates.install()
        await world.settle()

        let file = FileManager.default.temporaryDirectory.appending(path: "TerminationTest-\(UUID().uuidString)")
        try Data().write(to: file) // A file where the folder has to be
        defer { try? FileManager.default.removeItem(at: file) }
        let store = SettingsStore(repository: SettingsRepository(directory: file), applyToEngine: { _ in })
        store.update { $0.appearance.gaps.innerHorizontal = 41 }
        runTerminationHandlerOnce(updates, store)
        #expect(store.fileProblem != nil)
        assertEquals(world.relaunches.count, 1)
    }

    // MARK: The watching process

    /// Quits, and says at each step whether a crash would bring MarSpace back
    private func watchedSteps(_ world: UpdateWorld, _ updates: UpdateController, _ watch: CrashWatch) -> [String] {
        var steps: [String] = []
        func step(_ name: String) { steps.append("\(name): \(watch.isWatched)") }
        let previous = terminationHandler
        terminationHandler = StepsHandler { step("windows") }
        didRunTerminationHandler = false
        defer {
            terminationHandler = previous
            didRunTerminationHandler = false
        }
        world.beforeRelaunch = { step("relaunch") }
        runTerminationHandlerOnce(updates, .shared, watch)
        step("end")
        return steps
    }

    private func sleeper() -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sleep")
        process.arguments = ["60"]
        return process
    }

    /// The user wants MarSpace to end. A crash while it does so must not bring it back
    @Test func testAQuitEndsTheWatchingProcessFirst() throws {
        let (world, watch, watcher) = (UpdateWorld(), CrashWatch(), sleeper())
        try watcher.run()
        watch.start { watcher }
        assertEquals(watchedSteps(world, world.updates(), watch), ["windows: false", "end: false"])
        watcher.waitUntilExit()
        assertEquals(watcher.terminationStatus, SIGTERM)
    }

    /// Until the process of the updater has started, nobody else opens MarSpace after a crash
    @Test func testAnUpdateEndsTheWatchingProcessLast() async throws {
        let (world, watch, watcher) = (UpdateWorld(), CrashWatch(), sleeper())
        try watcher.run()
        watch.start { watcher }
        let updates = world.updates()
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        updates.install()
        await world.settle()
        assertEquals(watchedSteps(world, updates, watch), ["windows: true", "relaunch: true", "end: false"])
        watcher.waitUntilExit()
    }

    /// `killall MarSpace` ends it too. The windows, the settings and the update don't depend on it
    @Test func testAWatchingProcessThatIsGoneHoldsUpNothing() async throws {
        let (world, watch, watcher) = (UpdateWorld(), CrashWatch(), sleeper())
        try watcher.run()
        watch.start { watcher }
        kill(watcher.processIdentifier, SIGKILL)
        watcher.waitUntilExit()
        let updates = world.updates()
        updates.checkNow()
        await world.answer(.success(UpdateWorld.release("1.0.1")))
        updates.install()
        await world.settle()
        assertEquals(watchedSteps(world, updates, watch), ["windows: true", "relaunch: true", "end: false"])
        assertEquals(world.relaunches.count, 1)
    }

    // MARK: An error that ends MarSpace

    /// A file can't be written on a full disk, and an app can take its time to open. The windows of the hidden workspaces stayed in the corner then
    @Test func testAnErrorBringsTheWindowsBackBeforeItIsTold() {
        var steps: [String] = []
        let handler = StepsHandler { steps.append("windows") }
        let message = beforeEnding(with: "broken", handler) { message, _ in steps.append("told: \(message)") }
        assertEquals(steps, ["windows", "told: broken"])
        assertEquals(message, "broken")
        _ = beforeEnding(with: "too early", nil) { message, _ in steps.append("told: \(message)") } // MarSpace is just starting
        assertEquals(steps.last, "told: too early")
    }

    /// Bringing them back fails too: it isn't tried again, and both errors are told
    @Test func testAnErrorWhileTheWindowsComeBackIsToldWithTheFirstOne() {
        var told: [String] = [], runs = 0
        var handler: StepsHandler! = nil
        handler = StepsHandler {
            runs += 1
            _ = beforeEnding(with: "second", handler) { message, isDuringTermination in told.append("\(isDuringTermination) \(message)") }
        }
        _ = beforeEnding(with: "first", handler) { _, _ in }
        assertEquals(runs, 1)
        assertEquals(told.count, 1)
        #expect(told.first?.hasPrefix("true second") == true && told.first?.contains("first") == true)
    }

    /// The disk is full: the report of that can't be written either
    @Test func testAnErrorThatCantBeToldEnds() {
        var steps: [String] = []
        let handler = StepsHandler { steps.append("windows") }
        func tell(_ message: String, isDuringTermination: Bool) {
            steps.append("told")
            if steps.count > 10 { return } // It would go on forever
            _ = beforeEnding(with: "not written", handler, tell: tell)
        }
        _ = beforeEnding(with: "first", handler, tell: tell)
        assertEquals(steps, ["windows", "told", "told"])
    }

    /// The report asks to be posted, and the Swift runtime writes the last message of a process into the system log. Two errors, so that both ways to the message
    /// are there
    @Test func testAnErrorIsToldWithoutTheArgumentsOfTheCommandThatRan() {
        let command = parseCommand(["workspace", "private"]).cmdOrNil.orDie()
        var told: [String] = [], messages: [String] = []
        var handler: StepsHandler! = nil
        handler = StepsHandler {
            messages.append(beforeEnding(with: bugPrompt("second error", isDie: true), handler) { message, _ in told.append(message) })
        }
        $refreshSessionEvent.withValue(.socketServer(command.args)) {
            messages.append(beforeEnding(with: bugPrompt("first error", isDie: true), handler) { message, _ in told.append(message) })
        }
        assertEquals(told, messages)
        assertEquals(messages.count, 2)
        for message in messages { // What is broken, where, and in which command
            #expect(!message.contains("private"))
            #expect(message.contains("socketServer: workspace") && message.contains("first error") && message.contains("TerminationTest.swift:"))
        }
    }

    private final class StepsHandler: TerminationHandler {
        @MainActor private let step: () -> Void
        @MainActor init(_ step: @escaping () -> Void) { self.step = step }
        @MainActor func beforeTermination() { step() }
    }
}

struct PlaceAtQuitTest {
    private let main = MonitorRects(
        rect: Rect(topLeftX: 0, topLeftY: 0, width: 1800, height: 1169),
        visibleRect: Rect(topLeftX: 0, topLeftY: 39, width: 1800, height: 1130),
        isMain: true,
    )
    private let right = MonitorRects(
        rect: Rect(topLeftX: 1800, topLeftY: 0, width: 2560, height: 1440),
        visibleRect: Rect(topLeftX: 1800, topLeftY: 25, width: 2560, height: 1415),
        isMain: false,
    )
    /// Where a window of a workspace that isn't shown waits, nearly all of it off the screen
    private let corner = Rect(topLeftX: 1800 + 2560 - 1, topLeftY: 1440 - 1, width: 420, height: 400)

    /// A tiling window fills the part of its monitor that is free: below the menu bar, not behind it
    @Test func testATilingWindowFillsTheVisiblePartOfItsMonitor() {
        let window = Rect(topLeftX: 10, topLeftY: 50, width: 800, height: 1000)
        assertEquals(PlaceAtQuit.inTheMiddle(nil).request(from: window, [main, right]), .frame(CGPoint(x: 0, y: 39), CGSize(width: 1800, height: 1130)))
    }

    /// The windows of the second monitor stay on it (they all went to the main monitor: the place was counted from its
    /// corner)
    @Test func testAWindowStaysOnItsMonitor() {
        let window = Rect(topLeftX: 2000, topLeftY: 100, width: 800, height: 600)
        let size = CGSize(width: 1000, height: 700)
        assertEquals(PlaceAtQuit.inTheMiddle(size).request(from: window, [main, right]), .frame(CGPoint(x: 1800 + 780, y: 25 + 357.5), size))
    }

    @Test func testAWindowInTheCornerGoesToTheNearestMonitor() {
        assertEquals(PlaceAtQuit.inTheMiddle(nil).request(from: corner, [main, right]), .frame(CGPoint(x: 1800, y: 25), CGSize(width: 2560, height: 1415)))
    }

    /// A floating window that is bigger than the monitor starts at its corner, not left of it
    @Test func testAFloatingSizeBiggerThanTheMonitor() {
        let size = CGSize(width: 3000, height: 500)
        assertEquals(PlaceAtQuit.inTheMiddle(size).request(from: nil, [right, main]), .frame(CGPoint(x: 0, y: 39 + 315), size))
    }

    @Test func testNoMonitor() {
        assertEquals(PlaceAtQuit.inTheMiddle(nil).request(from: nil, []), nil)
    }

    /// It went to the middle of the screen with every update of MarSpace
    @Test func testAFloatingWindowOnTheScreenStaysWhereItIs() {
        let window = Rect(topLeftX: 3900, topLeftY: 1000, width: 420, height: 400)
        assertEquals(PlaceAtQuit.whereItIs.request(from: window, [main, right]), nil)
        assertEquals(PlaceAtQuit.whereItIs.request(from: nil, [main, right]), nil) // Its app doesn't answer
    }

    /// The user pushed it aside, and still sees it
    @Test func testAFloatingWindowThatIsMostlyBeyondTheEdgeStaysWhereItIs() {
        let window = Rect(topLeftX: 1800 + 2560 - 30, topLeftY: 1000, width: 420, height: 400)
        assertEquals(PlaceAtQuit.whereItIs.request(from: window, [main, right]), nil)
        assertEquals(PlaceAtQuit.outOfTheCorner(window).request(from: corner, [main, right]), .topLeft(window.topLeftCorner))
    }

    /// MarSpace crashed while the window was in its corner, or the monitor is gone: the user couldn't reach it
    @Test func testAFloatingWindowThatIsNotSeenGoesToTheMiddle() {
        let gone = Rect(topLeftX: 9000, topLeftY: 100, width: 420, height: 400)
        let middle = PlaceAtQuit.Request.frame(CGPoint(x: 1800 + 1070, y: 25 + 507.5), CGSize(width: 420, height: 400))
        assertEquals(PlaceAtQuit.whereItIs.request(from: corner, [main, right]), middle)
        assertEquals(PlaceAtQuit.outOfTheCorner(gone).request(from: corner, [main, right]), middle)
        assertEquals(PlaceAtQuit.given(FloatingFrame(gone, on: right.visibleRect)).request(from: corner, [main, right]), middle)
    }
}

/// The windows of one run of MarSpace, and what the next one finds
@MainActor
@Suite(.serializedGlobally)
struct FloatingWindowsOverARestartTest {
    private let frame = Rect(topLeftX: 1300, topLeftY: 700, width: 420, height: 300)

    init() { setUpWorkspacesForTests() }

    private func run(_ command: String) async throws {
        let result = try await runLightSession(.menuBarButton, .forceRun) { await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin) }
        assertEquals(result.exitCode.rawValue, EXIT_CODE_ZERO)
    }

    private func newWindow(at rect: Rect) -> TestWindow {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "here").floatingWindowsContainer, rect: rect)
    }

    /// - Returns: where the window is when MarSpace has quit
    private func quit(_ window: TestWindow) -> Rect? {
        _ = leaveOnTheScreen([window])
        return window.axRectForTest
    }

    @Test(arguments: [false, true])
    func testAFloatingWindowKeepsItsPlace(isWorkspaceHidden: Bool) async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run(isWorkspaceHidden ? "workspace other" : "workspace here")
        assertEquals(window.isHiddenInCorner, isWorkspaceHidden)
        let left = try #require(quit(window))
        assertEquals(left, frame)

        setUpWorkspacesForTests() // The next run finds the window where it was left, on a workspace that isn't shown
        try await run("workspace other")
        let again = newWindow(at: left)
        try await run("workspace other")
        #expect(again.isHiddenInCorner)
        try await run("workspace here")
        assertEquals(again.axRectForTest, frame)
    }

    /// MarSpace doesn't see it while it's off
    @Test func testAWindowThatWasMovedUnnoticedStaysThere() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run("workspace here")
        let moved = Rect(topLeftX: 10, topLeftY: 50, width: 500, height: 300)
        window.axRectForTest = moved
        assertEquals(quit(window), moved)
    }

    /// MarSpace sent it there, and its app hasn't done it yet
    @Test func testAWindowOnItsWayOutOfTheCornerArrives() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run("workspace other")
        window.isBusyForTest = true
        try await run("workspace here")
        #expect(window.axRectForTest != frame)
        assertEquals(quit(window), frame)
    }

    /// The other way round: the corner is still on its way when MarSpace quits
    @Test func testAWindowOnItsWayToTheCornerStays() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        window.isBusyForTest = true
        try await run("workspace other")
        assertEquals(quit(window), frame)
    }

    /// A command moved it while its workspace wasn't shown. Its app doesn't make it as big as it was asked
    @Test func testAWindowGetsTheFrameThatTheNextLayoutWouldGiveIt() {
        let window = newWindow(at: Rect(topLeftX: 0, topLeftY: 50, width: 420, height: 300))
        window.maximumSizeForTest = CGSize(width: 320, height: 300)
        window.floatingFrameToApply = FloatingFrame(frame, on: Workspace.get(byName: "here").workspaceMonitorInfo.visibleRect)
        assertEquals(quit(window), Rect(topLeftX: 1350, topLeftY: 700, width: 320, height: 300))
    }

    /// Minimized, or its app is hidden: it floats again afterwards
    @Test(arguments: [false, true])
    func testAFloatingWindowInAMacosStateStaysWhereItIs(isMinimized: Bool) async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        let container: NonLeafTreeNodeObject = isMinimized ? macosMinimizedWindowsContainer : Workspace.get(byName: "here").macOsNativeHiddenAppsWindowsContainer
        window.enterMacosNativeState(container, prevParentKind: .floatingWindowsContainer, adaptiveWeight: 1)
        assertEquals(quit(window), frame)
        #expect(WindowPlacement(of: window, nativeWindowId: 7, on: Workspace.get(byName: "here")).isFloating)
    }

    /// Its app was hidden (⌘H) while the user went to another workspace and back. It stayed in its corner, and its place was forgotten
    @Test func testAWindowOfAHiddenAppComesOutOfTheCorner() async throws {
        let window = try await windowOfAHiddenAppInTheCorner()
        try await run("workspace here")
        assertEquals(window.axRectForTest, frame)
        #expect(!window.isHiddenInCorner)
    }

    /// No session comes after that: it would stay in the corner when its app is back
    @Test func testAWindowOfAHiddenAppComesOutOfTheCornerWhenMarSpaceIsTurnedOff() async throws {
        let window = try await windowOfAHiddenAppInTheCorner()
        defer { (EngineState.shared.isEnabled, activeMode) = (true, mainModeId) } // For the suites without setUpWorkspacesForTests()
        try await run("enable off")
        assertEquals(window.axRectForTest, frame)
        #expect(!window.isHiddenInCorner)
    }

    /// A command moved it while it was in the corner
    @Test func testAWindowOfAHiddenAppGetsTheFrameThatWaitsForIt() async throws {
        let window = try await windowOfAHiddenAppInTheCorner()
        let given = Rect(topLeftX: 100, topLeftY: 100, width: 500, height: 400)
        window.floatingFrameToApply = FloatingFrame(given, on: Workspace.get(byName: "here").workspaceMonitorInfo.visibleRect)
        try await run("workspace here")
        assertEquals(window.axRectForTest, given)
        assertEquals(window.floatingFrameToApply, nil)
    }

    /// It went fullscreen by itself while it was in the corner: macOS puts it back there afterwards
    @Test func testAWindowInMacosFullscreenKeepsItsPlaceUntilItFloatsAgain() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run("workspace other")
        let workspace = Workspace.get(byName: "here")
        window.enterMacosNativeState(workspace.macOsNativeFullscreenWindowsContainer, prevParentKind: .floatingWindowsContainer, adaptiveWeight: 1)
        try await run("workspace here")
        #expect(window.axRectForTest != frame)
        try await exitMacOsNativeUnconventionalState(window: window, prevParentKind: .floatingWindowsContainer, workspace: workspace, .nonCancellable)
        try await run("workspace here")
        assertEquals(window.axRectForTest, frame)
    }

    private func windowOfAHiddenAppInTheCorner() async throws -> TestWindow {
        try await run("workspace here")
        let window = newWindow(at: frame)
        let container = Workspace.get(byName: "here").macOsNativeHiddenAppsWindowsContainer
        window.enterMacosNativeState(container, prevParentKind: .floatingWindowsContainer, adaptiveWeight: 1)
        try await run("workspace other")
        #expect(window.isHiddenInCorner)
        return window
    }

    /// A tile comes back into the layout
    @Test func testATileGoesToTheMiddle() {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "here").rootTilingContainer, rect: frame)
        assertEquals(window.placeAtQuit, .inTheMiddle(nil))
        window.lastFloatingSize = frame.size
        assertEquals(window.placeAtQuit, .inTheMiddle(frame.size))
        window.layoutReason = .macos(prevParentKind: .floatingWindowsContainer) // It floated before it was minimized, and is a tile now
        assertEquals(window.placeAtQuit, .inTheMiddle(frame.size))
        #expect(!WindowPlacement(of: window, nativeWindowId: 7, on: Workspace.get(byName: "here")).isFloating)
    }

    /// Reported by the owner: the widgets on their desktop were in the middle of the screen again and again. They are windows of Notification Center, and MarSpace
    /// knows them from the first click on one
    @Test func testAWidgetStaysWhereItIs() {
        let widget = Rect(topLeftX: 20, topLeftY: 50, width: 180, height: 180)
        let window = TestWindow.new(id: 1, parent: macosPopupWindowsContainer, rect: widget)
        window.lastFloatingSize = widget.size // Every window has it from the beginning
        assertEquals(quit(window), widget)
        assertEquals(window.sentFrames.count, 0)
    }

    /// It was a window before, or was taken for one. Who put it in the corner brings it back
    @Test func testAPopupInTheCornerGoesToTheMiddle() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run("workspace other")
        window.bind(to: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        #expect(window.isHiddenInCorner)
        assertEquals(quit(window), Rect(topLeftX: 750, topLeftY: 390, width: 420, height: 300))
    }

    /// Something went wrong, and MarSpace puts the windows back before it ends: that doesn't end with an error too
    @Test func testAWindowWithoutAMonitorGoesToTheMiddle() async throws {
        try await run("workspace here")
        let window = newWindow(at: frame)
        try await run("workspace other")
        #expect(window.isHiddenInCorner)
        let workspace = Workspace.get(byName: "here")
        let monitor = workspace.unbindFromParent()
        defer { workspace.bind(to: monitor.parent, adaptiveWeight: monitor.adaptiveWeight, index: monitor.index) } // The next test expects it there
        assertEquals(quit(window), Rect(topLeftX: 750, topLeftY: 390, width: 420, height: 300))
        assertEquals(window.placeAtQuit, .inTheMiddle(frame.size))
        window.unbindFromParent()
        assertEquals(window.placeAtQuit, .inTheMiddle(frame.size))
    }
}

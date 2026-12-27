import AppKit
import Common
import os

let windowsLogger = Logger(subsystem: aeroSpaceAppId, category: "windows")

// Potential alternative implementation
// https://github.com/swiftlang/swift-evolution/blob/main/proposals/0392-custom-actor-executors.md
// (only available since #macos14)
final class MacApp: AbstractApp {
    /*conforms*/ let pid: Int32
    /*conforms*/ let rawAppBundleId: String?
    let appId: KnownBundleId?
    /// Key-value observed (see ``RunningApp``): `activationPolicy`, `isHidden` and `isTerminated` are up to date and
    /// free to read. Its other properties ask Launch Services: not in a refresh session
    let nsApp: NSRunningApplication
    // periphery:ignore - keeps the observations of `nsApp`
    private let running: RunningApp
    private let axApp: ThreadGuardedValue<AXUIElement>
    private let appAxSubscriptions: ThreadGuardedValue<[AxSubscription]> // keep subscriptions in memory
    private let windows: ThreadGuardedValue<[UInt32: AxWindow]> = .init([:])
    var lastFocusedNativeWindowOpaqueId: OpaqueWindowId? = nil
    private var thread: Thread?
    /// A canceled job tells the window nothing, and the window waits for the end of the frame that it sent (`Window.followReport(_:at:)`).
    /// Whoever cancels one without sending a newer frame forgets the sent frame (`Window.invalidateSentFrame()`), unless the window, its app
    /// or MarSpace is gone
    private var setFrameJobs: [OpaqueWindowId: RunLoopJob] = [:]
    private var nativeWindows = NativeWindows()
    @MainActor private static var focusJob: RunLoopJob? = nil

    /// Asked when the app is registered, when it's activated and when it opens a window (see ``refreshName()``)
    /*conforms*/ private(set) var name: String?
    /*conforms*/ let bundleUrl: URL?
    /*conforms*/ var execPath: String? { nsApp.executableURL?.path }

    // todo think if it's possible to integrate this global mutable state to AeroSpace issue #1215
    //      and make deinitialization automatic in deinit
    @MainActor static var allAppsMap: [pid_t: MacApp] = [:]
    @MainActor private static var wipPids: [pid_t: AwaitableOneTimeBroadcastLatch] = [:]

    private init(
        _ running: RunningApp,
        bundleId: String?,
        _ axApp: AXUIElement,
        _ axSubscriptions: [AxSubscription],
        _ thread: Thread,
    ) {
        self.running = running
        self.nsApp = running.nsApp
        self.axApp = .init(axApp)
        self.pid = running.pid
        self.rawAppBundleId = bundleId
        self.appId = bundleId.flatMap { KnownBundleId.init(rawValue: $0) }
        self.name = running.nsApp.localizedName
        self.bundleUrl = running.nsApp.bundleURL
        assert(!axSubscriptions.isEmpty)
        self.appAxSubscriptions = .init(axSubscriptions)
        self.thread = thread
    }

    /// - Parameter running: not MarSpace itself: AX requests from the thread of an app crash if it's the own one (see ``RunningApps``)
    @MainActor @discardableResult static func getOrRegister(_ running: RunningApp) async throws -> MacApp? {
        let pid = running.pid
        if let existing = allAppsMap[pid] { return existing }
        // Don't perceive any of the lock screen windows as real windows
        // Otherwise, false positive ax notifications might trigger that lead to gcWindows
        let bundleId = running.bundleId
        if bundleId == lockScreenAppBundleId { return nil }
        let nsApp = running.nsApp
        let idForDebug = "PID: \(pid) ID: \(bundleId ?? nsApp.executableURL?.description ?? "")"
        try checkCancellation()
        if let wip = wipPids[pid] {
            try await wip.await(.cancellable)
            return allAppsMap[pid]
        }
        let wip = AwaitableOneTimeBroadcastLatch()
        wipPids[pid] = wip

        // The thread keeps its closure while the app runs: a weak reference, or the session would never be logged (see
        // SessionAxCost). The session waits for the subscriptions below
        let axCost = AxStats.session
        let thread = Thread { [weak axCost] in
            $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: idForDebug)) {
                let axApp = AXUIElementCreateApplication(pid)
                let handlers: HandlerToNotifKeyMapping = unsafe [
                    (refreshObs, [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]),
                ]
                let job = RunLoopJob(.cancellable)
                let subscriptions = AxStats.$session.withValue(axCost) {
                    (try? unsafe AxSubscription.bulkSubscribe(pid, axApp, job, handlers)) ?? []
                }
                let isGood = !subscriptions.isEmpty
                let app = isGood ? MacApp(running, bundleId: bundleId, axApp, subscriptions, Thread.current) : nil

                let appAxSubscriptionsThreadGuarded = app?.appAxSubscriptions
                let windowsThreadGuarded = app?.windows
                let axAppThreadGuarded = app?.axApp

                Task.startUnstructured { @MainActor in
                    allAppsMap[pid] = app
                    wipPids[pid] = nil
                    await wip.signalToAll()
                }
                if isGood {
                    CFRunLoopRun()

                    // Destroy AX objects in reverse order of their creation
                    appAxSubscriptionsThreadGuarded?.destroy()
                    windowsThreadGuarded?.destroy()
                    axAppThreadGuarded?.destroy()
                }
            }
        }
        thread.name = "AxAppThread \(idForDebug)"
        thread.start()

        try await wip.await(.cancellable)
        return allAppsMap[pid]
    }

    /// The name is a round trip to Launch Services: asked when something happens to the app, not in the refresh
    /// sessions and the queries (the menu bar and `list-windows` show it). An app can change its name after it was
    /// launched
    @MainActor func refreshName() { name = nsApp.localizedName }

    func nativeWindowId(of windowId: OpaqueWindowId) -> UInt32? { nativeWindows.nativeId(of: windowId) }

    func opaqueWindowId(of nativeWindowId: UInt32) -> OpaqueWindowId? { nativeWindows.window(of: nativeWindowId) }

    /// Where the window server has the window, without asking the app
    func rectOfWindowServer(_ windowId: OpaqueWindowId) -> Rect? {
        nativeWindows.nativeId(of: windowId).flatMap { id in WindowOnTheScreen.all(.optionAll).first { $0.id == id } }.map { Rect(topLeft: $0.bounds.origin, size: $0.bounds.size) }
    }

    /// See ``Window/askToClose()``. Nobody waits for the app: one that asks back can answer only when the user has
    func pressCloseButton(_ windowId: OpaqueWindowId, _ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        if serverArgs.options.isReadOnly { return }
        _ = withWindowAsync(windowId, .nonCancellable) { window, _ in
            let start = ContinuousClock.now
            let isPressed = window.get(Ax.closeButtonAttr)?.cast.perform(kAXPressAction) == true
            let duration = ContinuousClock.now - start
            let message = "close button of window \(windowId): pressed=\(isPressed) ms=\(duration.milliseconds)"
            // A session doesn't wait longer for a job of an app, and this one holds up its next session
            if duration > Self.answerDeadline {
                perfLogger.error("slow: \(message, privacy: .public)")
            } else {
                perfLogger.notice("\(message, privacy: .public)")
            }
            Task.startUnstructured { @MainActor in didAnswer() }
        }
    }

    @MainActor func askToQuit() -> Bool { nsApp.terminate() }

    /// Not waited for longer than ``answerDeadline``: the size as it was observed last
    @MainActor
    func getAxSize(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> CGSize? {
        try await answer(cm, orElse: { _ in Window.get(byId: windowId)?.observedFrame?.size }) {
            try await $0.ask(windowId, cm, orElse: { $0.observedFrame?.size }) { $0.read(Ax.sizeAttr) }
        }
    }

    /// Not waited for longer than ``answerDeadline``: the window that the app had focused, as far as MarSpace knows
    @MainActor
    func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        try await answer(cm, orElse: { MainActorRef($0.lastFocusedNativeWindowOpaqueId.flatMap(Window.get(byId:))) }) {
            MainActorRef(try await $0.askFocusedWindow(cm))
        }.value
    }

    // todo merge together with detectNewWindows
    @MainActor
    private func askFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        let isLocked = RunningApps.frontmost?.bundleId == lockScreenAppBundleId
        let focused = try await thread?.runInLoop(cm) { [pid, axApp, windows, nativeWindows] job in
            try NoAnswer.ofJob {
                try nativeWindows.readFocused(AxWindowSource(axApp: axApp.threadGuarded, pid: pid, job: job), &windows.threadGuarded, isLocked: isLocked)
            }
        }.get()
        guard let focused else { return nil }
        focused.reading?.logLooks()
        let (windowId, tabChanges) = nativeWindows.focused(focused, placeOf: Self.placeOf)
        for change in tabChanges { change.handOver() }
        return try await MacWindow.getOrRegister(windowId: windowId, macApp: self)
    }

    /// The focus went on to an empty workspace: a window that still waits for its app isn't raised anymore
    @MainActor static func cancelNativeFocus() {
        focusJob?.cancel()
        macosFocus.withdraw()
    }

    @MainActor func nativeFocus(_ windowId: OpaqueWindowId) {
        if serverArgs.options.isReadOnly { return }
        MacApp.focusJob?.cancel()
        // Performance optimization. If possible avoid doing AX requests
        // (important for apps which are slow at responding even such basic AX requests. E.g. Godot)
        // Beware of the macOS bug: AeroSpace issue #101
        if (!NSScreen.screensHaveSeparateSpaces || globalUnsortedMonitorInfos.count == 1) &&
            (lastFocusedNativeWindowOpaqueId == windowId || nativeWindows.count == 1)
        {
            activate(for: windowId)
        } else {
            MacApp.focusJob = withWindowAsync(windowId, .cancellable) { [pid] window, job in
                // Raise firstly to make sure that by the time we activate the app, the window would be already on top
                window.set(Ax.isMainAttr, true)
                window.perform(kAXRaiseAction)
                // The app may have taken its time, and the focus went on. It's canceled there too: no activation is sent after that
                Task.startUnstructured { @MainActor in
                    if !job.isCancelled { MacApp.allAppsMap[pid]?.activate(for: windowId) }
                }
            }
        }
    }

    @MainActor
    private func activate(for windowId: OpaqueWindowId) {
        macosFocus.macosIsTold(of: windowId, of: pid)
        nsApp.bringToTheFront()
    }

    /// See ``Window/sendAxFrame(_:_:generation:readBack:fitting:)``
    /// - Parameter fitting: the window is fitted into its tile here, on the thread of the app (see ``TileFitting``)
    func setAxFrame(_ windowId: OpaqueWindowId, _ topLeft: CGPoint?, _ size: CGSize?, generation: UInt, readBack: Bool, fitting: TileFitting?) {
        startFrameJob(windowId, generation: generation) { window, job in
            guard try setFrame(window, topLeft, size, job) else { return .notApplied }
            // What the app made of it, in the same job: it may refuse the size, or round it
            guard readBack, let frame = try AppBundle::getAxRect(window: window, job: job) else { return .applied }
            guard let fitting, let size else { return .readBack(frame, nil) }
            return try fit(window, into: fitting, sent: size, at: topLeft, frame, job)
        }
    }

    /// See ``Window/sendAxFrame(_:_:generation:readBack:fitting:)``
    func setFloatingFrame(_ windowId: OpaqueWindowId, _ frame: FloatingFrame, generation: UInt) {
        startFrameJob(windowId, generation: generation) { window, job in
            let start = ContinuousClock.now
            let asks = try setFrame(window, frame, job)
            let duration = ContinuousClock.now - start
            if duration > Window.slowFitting { // Also of an app that is too slow to answer at all
                let outcome = asks.map { "asked for its size \($0) times" } ?? "failed"
                perfLogger.error("slow floating frame: window \(windowId, privacy: .public), \(outcome, privacy: .public) in \(duration.milliseconds, privacy: .public) ms")
            }
            guard let asks else { return .notApplied }
            AxStats.recordSizeFitting(asks: asks - 1, duration: duration)
            if asks > 1 {
                layoutLogger.debug("floating window \(windowId, privacy: .public) had no room to grow where it was: asked again at its new place")
            }
            return try AppBundle::getAxRect(window: window, job: job).map { .readBack($0, floating: frame) } ?? .applied
        }
    }

    /// One at a time for a window: the last frame counts. The window is told how the job ended, also if the window isn't there anymore.
    /// Not if the job was canceled: see ``setFrameJobs``
    private func startFrameJob(
        _ windowId: OpaqueWindowId, generation: UInt, _ body: @escaping @Sendable (AXUIElement, RunLoopJob) throws -> FrameJobResult,
    ) {
        setFrameJobs.removeValue(forKey: windowId)?.cancel()
        let didEnd = { @Sendable (result: FrameJobResult) in
            _ = Task.startUnstructured { @MainActor in Window.get(byId: windowId)?.frameJobDidEnd(result, generation: generation) }
        }
        setFrameJobs[windowId] = withWindowAsync(windowId, .cancellable, orElse: { didEnd(.notApplied) }) { [axApp] window, job in
            didEnd(try disableAnimations(app: axApp.threadGuarded, job) { try body(window, job) })
        }
    }

    /// Before MarSpace quits. Nobody waits for the app here: `done` is left when the frame is set, or when it can't be (the window is gone).
    /// The jobs of an app run one after the other: the frame on its way is there before the window is asked where it is
    func setPlaceAtQuit(_ windowId: OpaqueWindowId, _ place: PlaceAtQuit, _ monitors: [MonitorRects], _ done: DispatchGroup) {
        if place.replacesTheFrameOnItsWay { setFrameJobs.removeValue(forKey: windowId)?.cancel() }
        guard let thread, let nativeWindowId = nativeWindows.nativeId(of: windowId) else { return }
        done.enter()
        thread.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { [axApp, windows] job in
            defer { done.leave() }
            guard let window = windows.threadGuarded[nativeWindowId]?.ax,
                  let request = place.request(from: try? AppBundle::getAxRect(window: window, job: job), monitors)
            else { return }
            try? disableAnimations(app: axApp.threadGuarded, job) {
                switch request {
                    case .topLeft(let topLeft): _ = try setFrame(window, topLeft, nil, job)
                    case .floating(let frame): _ = try setFrame(window, frame, job)
                    case .frame(let topLeft, let size): _ = try setFrame(window, topLeft, size, job)
                }
            }
        }
    }

    func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int? {
        try await thread?.runInLoop(cm) { [axApp] job in
            axApp.threadGuarded.get(Ax.windowsAttr)?.count
        }
    }

    /// Not waited for longer than ``answerDeadline``: the frame as it was observed last
    @MainActor
    func getAxRect(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Rect? {
        try await answer(cm, orElse: { _ in Window.get(byId: windowId)?.observedFrame }) {
            try await $0.ask(windowId, cm, orElse: { $0.observedFrame }) { readAxRect(of: $0) }
        }
    }

    /// One question about a window. If there is no answer, it's what MarSpace knows, and no miss of the app: what one window doesn't answer mustn't put its whole app aside.
    /// The questions about the app itself do that, every complete refresh session asks them
    @MainActor
    private func ask<T: Sendable>(
        _ windowId: OpaqueWindowId, _ cm: CancellationMode, orElse known: @MainActor (Window) -> T?, _ question: @Sendable @escaping (AXUIElement) -> AxAnswer<T>,
    ) async throws -> T? {
        switch try await withWindow(windowId, cm, { window, _ in question(window) }) {
            case .value(let value): value
            case .noAnswer: Window.get(byId: windowId).flatMap(known)
            case .noValue, .gone, nil: nil
        }
    }

    /// What a popup is by now: a window or a dialog. nil: still a popup, also while there is no answer. It's asked again by the next session
    @MainActor
    func askPopup(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> RecognizedWindow? {
        try await answer(cm, orElse: { _ in nil }) {
            guard case .success(let facts)? = try await $0.newWindowFacts(windowId, windowLevel, cm), facts.type != .popup else { return nil }
            return $0.recognized(windowId, facts)
        }
    }

    func isWindowHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool {
        return try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            window.isWindowHeuristic(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel)
        } == true
    }

    /// Without a deadline, for the reasons of ``askNewWindow(_:_:_:)``: the window goes where its type belongs. nil: no answer
    func getAxUiElementWindowType(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> AxUiElementWindowType? {
        let type = try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            NoAnswers.none { window.getWindowType(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel) }
        }
        return switch type {
            case .success(let type): type
            case .failure: nil
            case nil: .window
        }
    }

    /// The type of a new window and, if it's a dialog, the window that it belongs to. nil: no answer, see ``typeOfNewWindow(_:wasFloating:)``
    ///
    /// Without a deadline: it's asked once, and the window keeps the place of a wrong answer. A session doesn't get here while
    /// the app doesn't answer in time: it isn't asked for its windows then. Only an app that hangs right between the two holds
    /// the session up, until its requests time out
    @MainActor
    func askNewWindow(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> RecognizedWindow? {
        switch try await newWindowFacts(windowId, windowLevel, cm) {
            case .success(let facts): return recognized(windowId, facts)
            case nil: return RecognizedWindow(type: .window, dialogLink: nil)
            case .failure(let reason):
                windowsLogger.notice("window \(windowId, privacy: .public) of \(self.name ?? "pid \(self.pid)", privacy: .public): no answer about what it is (\(String(describing: reason), privacy: .public))")
                return nil
        }
    }

    /// nil: the app doesn't have the window anymore
    private func newWindowFacts(
        _ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode,
    ) async throws -> Result<NewWindowFacts, NoAnswer>? {
        try await withWindow(windowId, cm) { [nsApp, axApp, appId] window, job in
            NoAnswers.none { window.newWindowFacts(axApp: axApp.threadGuarded, appId, nsApp.activationPolicy, windowLevel) }
        }
    }

    @MainActor
    private func recognized(_ windowId: OpaqueWindowId, _ facts: NewWindowFacts) -> RecognizedWindow {
        guard let dialog = facts.dialog else { return RecognizedWindow(type: facts.type, dialogLink: nil) }
        let link = dialog.link(of: windowId, lastFocused: lastFocusedNativeWindowOpaqueId, opaqueId: { nativeWindows.register($0) })
        let message = "dialog \(windowId.description) of \(name ?? "pid \(pid)") belongs to \(link?.window.description ?? "no window"): " +
            "modal=\(dialog.isModal) ms=\(facts.dialogDuration.milliseconds)"
        // One job of the session that registers the window: a session doesn't wait longer for a job of an app
        if facts.dialogDuration > Self.answerDeadline {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.notice("\(message, privacy: .public)")
        }
        return RecognizedWindow(type: facts.type, dialogLink: link)
    }

    func isDialogHeuristic(_ windowId: OpaqueWindowId, _ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool {
        try await withWindow(windowId, cm) { [appId] window, job in
            window.isDialogHeuristic(appId, windowLevel)
        } == true
    }

    /// See ``Window/askForNativeState(_:)``. A job of its own: the frame that is on its way comes before it, and neither ends the other
    ///
    /// The answer doesn't tell whether the window can do it: one that can't be minimized takes the request and does nothing. That the attribute can't be set does
    /// (measured on macOS 27.2). It's in the log only: it isn't known whether every app tells the truth about it
    func askForNativeState(_ windowId: OpaqueWindowId, _ request: NativeStateRequest, _ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        let answered = { @Sendable in _ = Task.startUnstructured { @MainActor in didAnswer() } }
        let (attribute, value) = (request.attribute, request.value)
        _ = withWindowAsync(windowId, .nonCancellable, orElse: answered) { window, _ in
            defer { answered() }
            let start = ContinuousClock.now
            let isSettable = window.isSettable(attribute)
            let isTaken = window.set(attribute, value)
            let duration = ContinuousClock.now - start
            let message = "window \(windowId) was asked for \(attribute.key)=\(value): taken=\(isTaken) settable=\(isSettable) ms=\(duration.milliseconds)"
            // As for the close button: no session waits longer for a job of an app
            if duration > Self.answerDeadline {
                perfLogger.error("slow: \(message, privacy: .public)")
            } else {
                perfLogger.notice("\(message, privacy: .public)")
            }
        }
    }

    func dumpWindowAxInfo(windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> [String: Json] {
        try await withWindow(windowId, cm) { window, job in
            dumpAxRecursive(window, .window)
        } ?? [:]
    }

    func dumpAppAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await thread?.runInLoop(cm) { [axApp] job in
            dumpAxRecursive(axApp.threadGuarded, .app)
        } ?? [:]
    }

    func title(of windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        try await withWindow(windowId, cm) { window, _ in window.get(Ax.titleAttr) }
    }

    @MainActor
    func isMacosNativeFullscreen(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> Bool? {
        try await ask(windowId, cm, orElse: { $0.nativeStateAsKnown == .nativeFullscreen }) { $0.read(Ax.isFullscreenAttr) }
    }

    /// Not waited for longer than ``answerDeadline``: the state that the window is in for MarSpace (its container), so
    /// that nothing changes until the app answers
    @MainActor
    func getMacosWindowNativeState(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacosWindowNativeState? {
        try await answer(cm, orElse: { _ in Window.get(byId: windowId)?.nativeStateAsKnown }) {
            try await $0.ask(windowId, cm, orElse: { $0.nativeStateAsKnown }) { nativeState(of: $0) }
        }
    }

    @MainActor func getWindowLevel(_ windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        guard let nativeWindowId = nativeWindows.nativeId(of: windowId) else { return nil }
        return try await AppBundle::getWindowLevel(forNativeId: nativeWindowId, cm)
    }

    /// - Parameter pids: the apps that are asked for their windows, nil: every app, also the apps that aren't registered
    ///   yet. The windows of the others are what MarSpace knows of them (see `RefreshScope`)
    @MainActor static func refreshAllAndGetAliveWindowIds(
        frontmostAppBundleId: String?,
        only pids: Set<pid_t>? = nil,
    ) async throws -> [MacApp: [OpaqueWindowId: WindowLifeStatus]] {
        for app in MacApp.allAppsMap.values { // gc dead apps
            try checkCancellation()
            if app.nsApp.isTerminated {
                await app.destroy()
            }
        }
        var asked = 0
        defer { AxStats.session?.recordAppsAsked(asked, of: RunningApps.regular.count) }
        return try await withThrowingTaskGroup(
            of: (MainActorRef<MacApp>, [OpaqueWindowId: WindowLifeStatus])?.self,
            returning: [MacApp: [OpaqueWindowId: WindowLifeStatus]].self,
        ) { group in
            @MainActor func refreshTheApp(_ app: MacApp) {
                asked += 1
                let app = MainActorRef(app)
                group.addTask { @Sendable @MainActor in
                    return (app, try await app.value.aliveWindowIdsOrKnown(frontmostAppBundleId: frontmostAppBundleId))
                }
            }
            var result: [MacApp: [OpaqueWindowId: WindowLifeStatus]] = [:]
            // Register new apps, each one in its own task: an app that doesn't answer doesn't hold up the others (see
            // registerWithinDeadline). A new app launches: an event that asks every app
            for running in RunningApps.regular where pids?.contains(running.pid) ?? true {
                try checkCancellation()
                if pids != nil, MacApp.allAppsMap[running.pid] != nil { continue } // Refreshed below
                asked += 1
                let running = MainActorRef(running)
                group.addTask { @Sendable @MainActor in
                    guard let app = try await MacApp.registerWithinDeadline(running.value, .cancellable) else { return nil }
                    return (MainActorRef(app), try await app.aliveWindowIdsOrKnown(frontmostAppBundleId: frontmostAppBundleId))
                }
            }
            // The apps that aren't asked keep the windows that MarSpace knows of them: gathered in one pass
            if pids != nil {
                for window in MacWindow.allWindowsMap.values where !(pids?.contains(window.macApp.pid) ?? true) {
                    // The app quit (destroyed above): its windows are garbage collected
                    guard MacApp.allAppsMap[window.macApp.pid] === window.macApp else { continue }
                    result[window.macApp, default: [:]][window.windowId] = window.lifeStatus
                }
            }
            for app in MacApp.allAppsMap.values {
                try checkCancellation()
                if let pids {
                    if pids.contains(app.pid) { refreshTheApp(app) } else if result[app] == nil { result[app] = [:] } // No windows
                } else if app.nsApp.activationPolicy != .regular {
                    // "About this Mac" window, TouchID, and a lot of other utility windows
                    // We don't monitor them actively as we do for regular apps, but if a window of one of those utility
                    // apps got focused it will end up in allAppsMap
                    refreshTheApp(app)
                }
            }
            for try await case let (macAppRef, windowIds)? in group {
                result[macAppRef.value] = windowIds
            }
            return result
        }
    }

    /// Not waited for longer than ``answerDeadline``: the windows of the app as MarSpace has them, with their life
    /// statuses. Not none: they would be garbage collected as closed
    @MainActor private func aliveWindowIdsOrKnown(frontmostAppBundleId: String?) async throws -> [OpaqueWindowId: WindowLifeStatus] {
        try await answer(.cancellable, orElse: { $0.knownWindows }) {
            try await $0.refreshAndGetAliveWindowIds(frontmostAppBundleId: frontmostAppBundleId)
        }
    }

    @MainActor private var knownWindows: [OpaqueWindowId: WindowLifeStatus] {
        if thread == nil { return [:] } // The app ended while it was asked, see `destroy()`
        var result: [OpaqueWindowId: WindowLifeStatus] = [:]
        for window in MacWindow.allWindowsMap.values where window.macApp === self { result[window.windowId] = window.lifeStatus }
        return result
    }

    @MainActor private func refreshAndGetAliveWindowIds(frontmostAppBundleId: String?) async throws -> [OpaqueWindowId: WindowLifeStatus] {
        if nsApp.isTerminated {
            await destroy()
            return [:]
        }
        guard let thread else { return [:] }
        let isLocked = frontmostAppBundleId == lockScreenAppBundleId
        let reading = try await thread.runInLoop(.cancellable) { [pid, axApp, windows, nativeWindows] job in
            try NoAnswer.ofJob {
                try nativeWindows.read(AxWindowSource(axApp: axApp.threadGuarded, pid: pid, job: job), &windows.threadGuarded, isLocked: isLocked)
            }
        }.get()
        reading.logLooks()
        for change in nativeWindows.apply(reading, placeOf: Self.placeOf) { change.handOver() }
        let alive = nativeWindows.windows
        for windowId in setFrameJobs.keys where alive[windowId] == nil {
            setFrameJobs.removeValue(forKey: windowId)?.cancel()
        }
        return alive
    }

    @MainActor private static func placeOf(_ windowId: OpaqueWindowId) -> NativeWindows.Place? {
        switch Window.get(byId: windowId)?.parent {
            case nil: nil
            case is MacosPopupWindowsContainer: .popup
            case is MacosFullscreenWindowsContainer: .inMacosFullscreen
            default: .onTheDesktop
        }
    }

    private func destroy() async {
        _ = await Task.startUnstructured { @MainActor [pid] in MacApp.allAppsMap.removeValue(forKey: pid)?.answers.appDidEnd() }.result
        for (_, job) in setFrameJobs {
            job.cancel()
        }
        setFrameJobs = [:]
        thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable)) { job in CFRunLoopStop(CFRunLoopGetCurrent()) }
        thread = nil // Disallow all future job submissions
    }

    // MARK: An app that doesn't answer

    /// How long a session waits for an app (see ``AppAnswers``). Measured on 2026-11-27: a healthy app answers in
    /// milliseconds (the complete refresh sessions took 3-19 ms), one that launches within about a second (Chess
    /// registered in 1 s). A hung app answers only after the timeout of the accessibility API, about 1.5 s for each
    /// request: a hotkey waited 1.5-4.5 s while the frontmost app was stopped
    static let answerDeadline: Duration = .seconds(1)

    /// Whether the app answers in time, see ``answer(_:orElse:_:)``
    @MainActor private(set) lazy var answers = AppAnswers(
        pid: pid,
        engine: .shared,
        deadline: Self.answerDeadline,
        appName: { [weak self] in self.map { $0.name ?? "pid \($0.pid)" } ?? "an app that quit" },
        probe: { [weak self] pause in self?.startProbe(after: pause) },
        didRecover: { [pid] in scheduleCancellableCompleteRefreshSession(.appAnswered, scope: .app(pid)) },
    )

    /// The apps that launched and weren't registered within ``answerDeadline`` (their accessibility subscriptions): a
    /// session follows when they are, see ``registerWithinDeadline(_:_:)``
    @MainActor private static var lateRegistrations: Set<pid_t> = []

    /// What a session asks the app for, through ``AppAnswers``: every request that a session waits for goes through
    /// here, except what is asked once about a new window (``askNewWindow(_:_:_:)``) and the titles of a list
    /// (``AbstractApp/titles(of:)``). A new one that every complete refresh session asks each app is asked by the probe
    /// too, see `askLikeASession`.
    /// `fallback`: what MarSpace knows without asking, the answer while the app doesn't answer in time
    @MainActor
    private func answer<T: Sendable>(
        _ cm: CancellationMode,
        orElse fallback: @MainActor (MacApp) -> T,
        _ request: @escaping @MainActor @Sendable (MacApp) async throws -> T,
    ) async throws -> T {
        let app = MainActorRef(self)
        return try await answers.answer(cm, orElse: { fallback(self) }) {
            do {
                return try await request(app.value)
            } catch let reason as NoAnswer {
                // It ended, and macOS didn't say so yet (`NSRunningApplication.isTerminated`): its windows go now. An app that is still ending keeps them until then
                if !isProcessAlive(app.value.pid) { await app.value.destroy() }
                throw reason
            }
        }
    }

    /// The request that missed the deadline waits behind the job that the app is busy with: a probe after it tells when
    /// the app answers again (see ``probe(_:_:pid:name:_:)``)
    @MainActor
    private func startProbe(after pause: Duration) {
        Task.startUnstructured { @MainActor [weak self] in
            // Not on the thread of the app: the frames of its windows are set there meanwhile
            if pause > .zero { try? await Task.sleep(for: pause) }
            guard let self else { return } // The app quit
            let (pid, name) = (pid, name ?? "pid \(pid)")
            thread?.runInLoopAsync(job: RunLoopJob(.nonCancellable), autoCheckCancelled: false) { [axApp, windows] job in
                MacApp.probe(axApp, windows, pid: pid, name: name, job)
            }
        }
    }

    /// On the thread of the app: asks it for something that it always has, its role. That the thread got to the probe
    /// doesn't mean that the app answers: the request that it was busy with may have timed out (the accessibility API
    /// gives up after about 1.5 s), the app may still be hung. When it is asked again is up to ``AppAnswers``
    ///
    /// When it answers, it's asked what a session asks it: an app that answers one small request can still be too slow for
    /// the many of a session
    private static func probe(
        _ axApp: ThreadGuardedValue<AXUIElement>,
        _ windows: ThreadGuardedValue<[UInt32: AxWindow]>,
        pid: pid_t,
        name: String,
        _ job: RunLoopJob,
    ) {
        let cost = SessionAxCost(.probe(app: name)) // Its calls and its duration are a line of the perf log
        defer { cost.sessionDidFinish() }
        let start = ContinuousClock.now
        let outcome = AxStats.$session.withValue(cost) {
            Result {
                if case .noAnswer(let reason) = axApp.threadGuarded.read(Ax.roleAttr) { throw reason }
                return try timeToAnswer(deadline: answerDeadline) {
                    try askLikeASession(AxWindowSource(axApp: axApp.threadGuarded, pid: pid, job: job), windows.threadGuarded, isInTime: $0)
                }
            }
        }
        let duration = ContinuousClock.now - start
        Task.startUnstructured { @MainActor in
            guard let answers = MacApp.allAppsMap[pid]?.answers else { return }
            switch outcome {
                case .success(let duration): answers.didAnswerProbe(in: duration)
                case .failure: answers.didNotAnswerProbe(after: duration)
            }
        }
    }

    /// The app, registered within ``answerDeadline``. An app that launched and doesn't answer its accessibility
    /// subscriptions in time isn't waited for: its registration goes on, and a session follows when it's done. No deadline
    /// for the same requests as in ``AppAnswers``
    @MainActor
    static func registerWithinDeadline(_ running: RunningApp, _ cm: CancellationMode) async throws -> MacApp? {
        let pid = running.pid
        if let existing = allAppsMap[pid] { return existing }
        if cm == .nonCancellable || isStartup { return try await getOrRegister(running) }
        if lateRegistrations.contains(pid) { return nil }
        let runningRef = MainActorRef(running)
        switch try await withDeadline(answerDeadline, { try await getOrRegister(runningRef.value).map(MainActorRef.init) }) {
            case .answered(let app): return app?.value
            case .deadlinePassed:
                lateRegistrations.insert(pid)
                perfLogger.error("pid \(pid) isn't registered within \(String(describing: answerDeadline), privacy: .public): the sessions go on without it until it is")
                Task.startUnstructured { @MainActor in
                    defer { lateRegistrations.remove(pid) }
                    // The registration that is under way (see wipPids)
                    if (try? await getOrRegister(runningRef.value)) != nil { scheduleCancellableCompleteRefreshSession(.appAnswered, scope: .app(pid)) }
                }
                return nil
        }
    }

    private func withWindow<T>(
        _ windowId: OpaqueWindowId,
        _ cm: CancellationMode,
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> T?,
    ) async throws -> T? {
        guard let nativeWindowId = nativeWindows.nativeId(of: windowId) else { return nil }
        return try await thread?.runInLoop(cm) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return nil }
            return try body(window.ax, job)
        }
    }

    /// - Parameter gone: the app doesn't have the window anymore, `body` doesn't run
    private func withWindowAsync(
        _ windowId: OpaqueWindowId, _ cm: CancellationMode, orElse gone: @Sendable @escaping () -> Void = {},
        _ body: @Sendable @escaping (AXUIElement, RunLoopJob) throws -> (),
    ) -> RunLoopJob {
        guard let nativeWindowId = nativeWindows.nativeId(of: windowId), let thread else {
            gone()
            return .cancelled
        }
        return thread.runInLoopAsync(job: RunLoopJob(cm)) { [windows] job in
            guard let window = windows.threadGuarded[nativeWindowId] else { return gone() }
            try? body(window.ax, job)
        }
    }
}

private final class AxWindow {
    let ax: AXUIElement
    // periphery:ignore
    private let axSubscriptions: [AxSubscription] // keep subscriptions in memory

    private init(_ ax: AXUIElement, _ axSubscriptions: [AxSubscription]) {
        self.ax = ax
        assert(!axSubscriptions.isEmpty)
        self.axSubscriptions = axSubscriptions
    }

    static func new(_ ax: AXUIElement, _ pid: pid_t, _ job: RunLoopJob) throws -> AxWindow? {
        let handlers: HandlerToNotifKeyMapping = unsafe [
            (refreshObs, [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification, kAXWindowMiniaturizedNotification]),
            (movedObs, [kAXMovedNotification]),
            (resizedObs, [kAXResizedNotification]),
        ]
        let subscriptions = try unsafe AxSubscription.bulkSubscribe(pid, ax, job, handlers)
        return !subscriptions.isEmpty ? AxWindow(ax, subscriptions) : nil
    }
}

/// The app itself, on its thread
private struct AxWindowSource: NativeWindowSource {
    let axApp: AXUIElement
    let pid: pid_t
    let job: RunLoopJob

    /// The focus in a sheet is the focus of its window
    func focused() throws -> WindowIdAndAxUiElement? { try NoAnswers.none { axApp.focusedWindowOfApp.map { ($0.windowId, $0.ax.cast) } }.get() }
    /// Also none of the ids of its windows is without an answer: a window would be missing
    func listed() throws -> [WindowIdAndAxUiElement] { try NoAnswers.none { axApp.get(Ax.windowsAttr) ?? [] }.get() }
    func exists(_ window: AxWindow) -> Bool { window.ax.isStillAWindow }

    func keep(_ window: AXUIElement) throws -> KeptNativeWindow<AxWindow> {
        // Delay new window detection if mouse is down
        // It helps with apps that allow dragging their tabs out to create new windows
        // AeroSpace issue #1001
        // Not when MarSpace starts: the windows that are there aren't new, and only the startup session puts them back
        // into the layout of the previous run (with the button down, it found no windows: they all came later, as new
        // windows in an arbitrary order)
        if isLeftMouseButtonDown && !isStartup { return .waitsForTheMouse }
        return try AxWindow.new(window, pid, job).map { .kept($0) } ?? .refused
    }

    func frame(of window: AXUIElement) -> CGRect? { axRect(of: window).map { CGRect(x: $0.topLeftX, y: $0.topLeftY, width: $0.width, height: $0.height) } }
    func tabBar(of window: AXUIElement) -> NativeWindows.TabBar { window.tabBar }

    func framesOfWindowServer() -> [UInt32: CGRect] {
        Dictionary(WindowOnTheScreen.all(.optionAll).map { ($0.id, $0.bounds) }, uniquingKeysWith: { first, _ in first })
    }

    func checkGoesOn() throws { try job.checkCancellation() }
}

/// What a complete refresh session asks an app, for the probe (see `AppAnswers`): the same reads, by the functions that the
/// session calls. Every one has a deadline of its own in a session, but the native states are asked for at once, and they
/// wait for each other on the thread of the app. The answers are dropped: what they change is up to the session that follows
///
/// The questions that only some windows need are left out, because most apps are never asked them: where a floating window is and
/// how big, and whether a popup is a window by now. An app that is too slow only for these passes the probe and misses the
/// deadline again: the pauses before it's asked again grow, so it can't hold the sessions up more than any other app (see
/// `AppAnswers`)
///
/// Throws ``NoAnswer`` where a session would miss it too
/// - Parameter isInTime: false: it's too late for a session already, the app isn't kept busy with the rest
private func askLikeASession(_ app: AxWindowSource, _ windows: [UInt32: AxWindow], isInTime: () -> Bool) throws {
    struct TooLate: Error {}
    _ = try app.focused()
    guard isInTime() else { return }
    let listed: [WindowIdAndAxUiElement], existing: [UInt32: AxWindow]
    do {
        (listed, existing) = try NativeWindows.list(app, windows, checkGoesOn: { if !isInTime() { throw TooLate() } })
    } catch is TooLate { return }
    // The session registers the windows that the app opened meanwhile, and asks for their native states too
    for window in existing.mapValues(\.ax).adding(listed: listed).values {
        guard isInTime() else { return }
        _ = nativeState(of: window)
    }
}

extension Dictionary where Key == UInt32 {
    /// The windows (by their native id) that still exist: a window that its app lists does, only the others are asked
    /// (a window on another macOS Space or a background tab isn't listed). Asking is an accessibility call per window,
    /// in every refresh session
    /// - Parameter checkGoesOn: before every window that is asked, see `NativeWindows.list`
    func filterExisting(listed: Set<UInt32>, checkGoesOn: () throws -> Void, isWindow: (Value) -> Bool) rethrows -> [UInt32: Value] {
        try filter { id, window in
            if listed.contains(id) { return true }
            try checkGoesOn()
            return isWindow(window)
        }
    }

    /// With the windows that the app lists and that aren't known yet
    func adding(listed: [(windowId: UInt32, ax: Value)]) -> [UInt32: Value] {
        merging(listed.lazy.map { ($0.windowId, $0.ax) }) { known, _ in known }
    }
}

private func getAxRect(window: AXUIElement, job: RunLoopJob) throws -> Rect? {
    try job.checkCancellation()
    return axRect(of: window)
}

/// The frame of the window: its position and size, in one round trip to the app
func readAxRect(of window: some AxUiElementMock) -> AxAnswer<Rect> {
    let answer = window.readAll(Ax.topLeftCornerAttr, Ax.sizeAttr)
    guard case .value(let (topLeftCorner?, size?)) = answer else { return AxAnswer(answer) }
    return .value(Rect(topLeft: topLeftCorner, size: size))
}

/// nil: also if there was no answer
func axRect(of window: some AxUiElementMock) -> Rect? { readAxRect(of: window).value }

/// The native state of the window: fullscreen and minimized, in one round trip to the app
func nativeState(of window: some AxUiElementMock) -> AxAnswer<MacosWindowNativeState> {
    let answer = window.readAll(Ax.isFullscreenAttr, Ax.minimizedAttr)
    guard case .value(let (isFullscreen, isMinimized)) = answer else { return AxAnswer(answer) }
    return .value(isFullscreen == true ? .nativeFullscreen : isMinimized == true ? .nativeMinimized : .normal)
}

/// Asks the window for less while it rounds its tile up (see ``TileFitting/negotiate(sent:got:_:)``), and moves it to
/// its place for what it took, if that's not where it was sent. Every ask is a write and a read of the size, on the
/// thread of the app
///
/// - Parameter frame: read back after the frame was sent
private func fit(
    _ window: AXUIElement,
    into fitting: TileFitting,
    sent size: CGSize,
    at topLeft: CGPoint?,
    _ frame: Rect,
    _ job: RunLoopJob,
) throws -> FrameJobResult {
    let start = ContinuousClock.now
    let negotiation = try fitting.negotiate(sent: size, got: frame.size) { request in
        try job.checkCancellation()
        guard window.set(Ax.sizeAttr, request) else { return nil }
        try job.checkCancellation()
        return window.get(Ax.sizeAttr)
    }
    guard let negotiation else { return .notApplied }
    let duration = ContinuousClock.now - start
    AxStats.recordSizeFitting(asks: max(0, negotiation.answers.count - 1), duration: duration)
    // The layout that sent the frame didn't know what the window makes of its tile: it's centered on it now
    let placed = fitting.topLeft(for: negotiation.fit)
    let fitted = FittedFrame(negotiation: negotiation, topLeft: placed, duration: duration)
    // Neither its size nor its place changed since the frame was read
    guard placed != topLeft || negotiation.askedAgain else { return .readBack(frame, fitted) }
    // Also where it was sent already: an ask for less can move the window (macOS keeps it on the screen)
    try job.checkCancellation()
    guard window.set(Ax.topLeftCornerAttr, placed) else { return .notApplied }
    try job.checkCancellation()
    return .readBack(try AppBundle::getAxRect(window: window, job: job) ?? frame, fitted)
}

/// See ``FloatingFrame/apply(resize:frame:move:)``
private func setFrame(_ window: AXUIElement, _ frame: FloatingFrame, _ job: RunLoopJob) throws -> Int? {
    try frame.apply(
        resize: { size in
            try job.checkCancellation()
            return window.set(Ax.sizeAttr, size)
        },
        frame: { try AppBundle::getAxRect(window: window, job: job) },
        move: { topLeft in
            try job.checkCancellation()
            return window.set(Ax.topLeftCornerAttr, topLeft)
        },
    )
}

/// Returns false if any of the AX writes failed
private func setFrame(_ window: AXUIElement, _ topLeft: CGPoint?, _ size: CGSize?, _ job: RunLoopJob) throws -> Bool {
    // Set size and then the position. The order is important AeroSpace issue #143
    //                                                        AeroSpace issue #335
    var isApplied = true
    if let size { isApplied = window.set(Ax.sizeAttr, size) && isApplied }
    try job.checkCancellation()
    if let topLeft { isApplied = window.set(Ax.topLeftCornerAttr, topLeft) && isApplied } else { return isApplied }
    try job.checkCancellation()
    if let size { isApplied = window.set(Ax.sizeAttr, size) && isApplied }
    return isApplied
}

// Some undocumented magic
// References: https://github.com/koekeishiya/yabai/commit/3fe4c77b001e1a4f613c26f01ea68c0f09327f3a
//             https://github.com/rxhanson/Rectangle/pull/285
private func disableAnimations<T>(app: AXUIElement, _ job: RunLoopJob, _ body: () throws -> T) throws -> T {
    let wasEnabled = app.get(Ax.enhancedUserInterfaceAttr) == true
    if wasEnabled {
        app.set(Ax.enhancedUserInterfaceAttr, false)
    }
    defer {
        if wasEnabled {
            app.set(Ax.enhancedUserInterfaceAttr, true)
        }
    }
    try job.checkCancellation()
    return try body()
}

final class MainActorRef<T>: Sendable {
    @MainActor var value: T
    @MainActor public init(_ value: T) { self.value = value }
}

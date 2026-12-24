import AppKit
import Common
import Synchronization

// Two fingers sideways on the trackpad move through the columns of a scrolling workspace (see Layout.scrolling), like the
// view of niri and Hyprland follows the fingers. Three fingers aren't seen by apps on macOS (only by the system, or by a
// private framework), so it's the scroll events of two fingers: a gesture that goes sideways over a monitor that shows
// a scrolling workspace is taken from the app under the mouse, every other one is left to it (scrolling up and down,
// sideways where the app uses it, see `SidewaysSwipeUse`, sideways over a tiling workspace, a mouse wheel).
//
// The windows move by whole columns: a column per `ColumnScrollGesture.columnDistance` of the fingers, through the focus,
// like `focus left` and `focus right`. Moving windows along with every scroll event through the accessibility API would
// lag behind the fingers.
//
// An app never sees a part of a gesture that MarSpace takes. The events are kept back until it's clear whose gesture it is,
// then the app gets all of them, or none. It used to get the beginning and a made-up end: a list whose rows can be swiped
// (NSTableView) follows a swipe in a loop of its own from its first event on, and the made-up end (a canceled gesture)
// didn't end the loop. Mail froze when a mail was swiped.
//
// The event tap runs on a thread of its own: the scroll events of every app pass through it, and the main thread may be
// busy. It reads what it needs (`TrackpadColumnScrolling.shared`) under a mutex, the main actor writes it after layouts.

/// The gesture of two fingers that the trackpad reports with scroll events: whether it's taken from the app, and how far
/// the screen moves along the columns. A pure state machine
struct ColumnScrollGesture: Sendable, Equatable {
    /// The fingers' distance (scroll points) for a column
    static let columnDistance: CGFloat = 110
    /// The fingers' distance after which it's clear whether the gesture goes sideways
    static let decisionDistance: CGFloat = 6
    /// A shorter gesture that is taken moves no column: the fingers only brushed the trackpad
    static let flickDistance: CGFloat = 30

    enum State: Sendable, Equatable {
        /// No gesture is under way
        case idle
        /// Too short to tell the direction, or it isn't known yet who uses a sideways swipe there: the events are kept back
        case undecided(dx: CGFloat, dy: CGFloat)
        /// Sideways: the gesture (and its momentum after the fingers left the trackpad) moves the columns
        case taken
        /// Left to the app until the fingers leave the trackpad, it got the beginning
        case left
    }

    enum Phase: Sendable, Equatable {
        /// The fingers touch the trackpad (also the "may begin" phase)
        case began
        case changed
        /// The fingers left the trackpad, or the gesture was canceled
        case ended
        /// The scrolling goes on by itself after the fingers left
        case momentum
        /// Not a phase of a gesture: a mouse wheel
        case none
    }

    /// What becomes of a scroll event
    enum Verdict: Sendable, Equatable {
        /// The app gets it
        case pass
        /// Kept back until the gesture is decided
        case hold
        /// The gesture is the app's: it gets the events that were kept back, then this one
        case release
        /// The gesture moves the columns: the app gets neither this event nor the ones that were kept back
        case take

        var isForApp: Bool { self == .pass || self == .release }
    }

    /// Who uses a sideways swipe where the fingers are (see ``sidewaysSwipeUse(at:)``)
    enum SwipeUser: Sendable, Equatable {
        /// Nothing there uses it: it moves the columns
        case columns
        /// The app uses it there (see ``SidewaysSwipeUse``)
        case app
        /// The app was asked and hasn't answered yet
        case unknown
    }

    private(set) var state: State = .idle
    /// The fingers haven't left the trackpad yet
    private var isOnTrackpad = false
    private var distance: CGFloat = 0
    /// The columns that the gesture moved so far
    private var moved = 0

    /// Not the app's, and not over yet: the app must not get the rest of it. The momentum doesn't count: it has no end if
    /// the fingers stopped before they left. Seen on macOS 27.2: an `NSTableView` with row actions that gets only the
    /// momentum, or only the rest of a gesture, ignores it (one that gets only the beginning never leaves its event
    /// tracking loop)
    var isUnderWay: Bool { isOnTrackpad && state != .left }

    /// It goes sideways, only the answer who uses that is missing (see ``SwipeUser/unknown``)
    var isWaitingForSwipeUser: Bool {
        if case .undecided(let dx, let dy) = state { dx + dy >= Self.decisionDistance } else { false }
    }

    /// - Parameter isWanted: a gesture that begins now may move columns: over a scrolling workspace, from a trackpad, with
    ///   the modifiers of the settings
    /// - Parameter swipeUser: who uses a sideways swipe at the place of the gesture
    /// - Parameter dx: the scrolling sideways, as apps get it (positive: the content follows fingers that go right)
    /// - Returns: what becomes of the event, and how many columns the screen moves (negative: to the left)
    mutating func handle(
        _ phase: Phase,
        dx: CGFloat,
        dy: CGFloat,
        isWanted: @autoclosure () -> Bool,
        swipeUser: SwipeUser,
    ) -> (verdict: Verdict, columns: Int) {
        defer { if phase == .ended, state == .left { state = .idle } }
        switch phase {
            case .none: return (.pass, 0)
            case .momentum: return (state == .taken ? .take : .pass, 0) // Its momentum doesn't reach the app, nor moves columns
            case .began:
                isOnTrackpad = true
                // Also after "may begin": what the app got the beginning of is its own, whatever changed meanwhile
                if state == .left { return (.pass, 0) }
                guard isWanted() else { return (leaveToApp(), 0) }
                // Also after "may begin": the same gesture, its events stay kept back
                state = .undecided(dx: 0, dy: 0)
                (distance, moved) = (0, 0)
            case .changed: break
            case .ended: isOnTrackpad = false
        }
        switch state {
            case .idle, .left:
                // Idle: the beginning was missed (the tap was disabled), the app may have seen it
                state = .left
                return (.pass, 0)
            case .undecided(let sumX, let sumY):
                let (sumX, sumY) = (sumX + abs(dx), sumY + abs(dy))
                distance += dx
                let isDirectionKnown = sumX + sumY >= Self.decisionDistance
                let isSideways = sumX > sumY * 1.5
                if swipeUser == .app || isDirectionKnown && !isSideways { return (leaveToApp(), 0) }
                if isDirectionKnown && swipeUser == .columns {
                    state = .taken
                    return (.take, phase == .ended ? flick() : step())
                }
                if phase == .ended { return (leaveToApp(), 0) } // The fingers barely moved, or the app hasn't answered
                state = .undecided(dx: sumX, dy: sumY)
                return (.hold, 0)
            case .taken:
                distance += dx
                return (.take, phase == .ended ? flick() : step())
        }
    }

    /// The gesture is left to the app, with the events that were kept back
    mutating func leaveToApp() -> Verdict {
        defer { state = .left }
        return if case .undecided = state { .release } else { .pass }
    }

    /// The fingers left the trackpad. A quick flick that didn't reach the distance of a column moves one: it was meant to
    private mutating func flick() -> Int {
        let columns = step()
        return moved == 0 && abs(distance) >= Self.flickDistance ? (distance > 0 ? -1 : 1) : columns
    }

    /// The fingers going right move the strip right: the columns on the left come in
    private mutating func step() -> Int {
        let columns = Int(distance / Self.columnDistance)
        distance -= CGFloat(columns) * Self.columnDistance
        moved += abs(columns)
        return -columns
    }
}

/// The events of a gesture that isn't decided yet: the app gets all of them, in their order, or none
struct HeldBackEvents<Event> {
    private var events: [Event] = []

    /// - Returns: the events that the app gets before this one
    mutating func carryOut(_ verdict: ColumnScrollGesture.Verdict, of event: @autoclosure () -> Event?) -> [Event] {
        switch verdict {
            case .pass: return []
            case .hold:
                if let event = event() { events.append(event) }
                return []
            case .release:
                defer { events = [] }
                return events
            case .take:
                events = []
                return []
        }
    }
}

extension HeldBackEvents: Sendable where Event: Sendable {}

enum TrackpadColumnScrolling {
    /// What the event tap reads, on its thread
    struct Shared: Sendable {
        /// The monitors (top left origin) that show a scrolling workspace
        var screens: [Rect] = []
        /// Windows over the columns that keep their gestures: the floating windows
        var excluded: [Rect] = []
        /// The windows of MarSpace that take the mouse (the window of MarSpace, the panel of the menu bar), wherever they are
        /// in the stacking: a gesture over one of them is its own where it's in front, not where the window of another app
        /// covers it (see ``isOwnWindowInFront(at:of:)``)
        var ownWindows: [OwnWindow] = [] {
            didSet { if ownWindows != oldValue { ownWindowsGeneration &+= 1 } }
        }
        /// Changes with ``ownWindows``: the window server is asked outside the lock, the main actor may publish other
        /// windows meanwhile
        var ownWindowsGeneration: UInt = 0
        /// Exactly these modifiers are held during a gesture that moves columns: e.g. none, or Option
        var modifiers: CGEventFlags = []
        /// The columns move the other way around than macOS scrolls
        var isReversed = false
        private(set) var gesture = ColumnScrollGesture()
        private var heldBack = HeldBackEvents<EventCopy>()
        /// Of the latest gesture that may move columns
        private(set) var question: SwipeUserQuestion? = nil

        /// A scroll event of the gesture, at `location` with exactly `modifiers` held (see ``ColumnScrollGesture/handle(_:dx:dy:isWanted:swipeUser:)``)
        /// - Parameter isContinuous: from a trackpad (or a Magic Mouse), not from the steps of a mouse wheel
        /// - Parameter isOwnWindowInFront: the answer of the window server about ``ownWindowsToAsk(_:at:)`` of
        ///   `generation`: one of them is in front at the location
        /// - Parameter copy: of the event, if it's kept back
        /// - Returns: nil if the event begins a gesture and the windows of MarSpace changed since they were asked about: ask
        ///   again
        mutating func handle(
            _ phase: ColumnScrollGesture.Phase,
            dx: CGFloat,
            dy: CGFloat,
            at location: CGPoint,
            modifiers: CGEventFlags,
            isContinuous: Bool,
            ownWindowsGeneration generation: UInt,
            isOwnWindowInFront: Bool,
            copy: @autoclosure () -> EventCopy?,
        ) -> Outcome? {
            if generation != ownWindowsGeneration && phase == .began { return nil }
            let own = ownWindows
            // Only a beginning needs it: the other events of every gesture pass by the scans
            let isWanted = phase == .began && isContinuous && modifiers == self.modifiers &&
                screens.contains { $0.contains(location) } && !excluded.contains { $0.contains(location) } &&
                !(own.contains { $0.rect.contains(location) } && isOwnWindowInFront)
            let asks = isWanted && gesture.state != .left && !isAskedAlready(at: location)
            if asks { question = SwipeUserQuestion(id: (question?.id ?? 0) &+ 1, location: location) }
            let isUnanswered = phase == .ended && gesture.isWaitingForSwipeUser && question?.answer == .unknown
            let (verdict, columns) = gesture.handle(
                phase, dx: isReversed ? -dx : dx, dy: dy, isWanted: isWanted, swipeUser: question?.answer ?? .unknown,
            )
            return Outcome(
                verdict: verdict, before: heldBack.carryOut(verdict, of: copy()), columns: columns,
                asks: asks ? question : nil, isUnanswered: isUnanswered, needsTap: needsTap,
            )
        }

        /// A monitor shows a scrolling workspace, or the gesture under way isn't over: an app that got the rest of it
        /// would have a part of a gesture
        var needsTap: Bool { !screens.isEmpty || gesture.isUnderWay }

        /// The fingers that rest on the trackpad ("may begin") begin a gesture twice: one question
        private func isAskedAlready(at location: CGPoint) -> Bool {
            if case .undecided = gesture.state { question?.location == location } else { false }
        }

        /// The app answered who uses a sideways swipe. An answer about an earlier gesture is too late
        mutating func answer(_ asked: SwipeUserQuestion, _ user: ColumnScrollGesture.SwipeUser) {
            if question?.id == asked.id { question?.answer = user }
        }

        /// The tap starts, or goes on after macOS disabled it: events passed by it, the rest of the gesture under way is the
        /// app's. Not with the events that were kept back: its end may have passed already, and a list that gets a
        /// beginning waits for the end. It ignores a gesture without its beginning (see ``ColumnScrollGesture/isUnderWay``)
        mutating func forgetGesture() {
            gesture = ColumnScrollGesture()
            heldBack = HeldBackEvents()
        }

        /// The windows of MarSpace to ask the window server about for an event at `location`: the ones there, when the
        /// event can begin a gesture. Usually none: nothing to ask
        func ownWindowsToAsk(_ phase: ColumnScrollGesture.Phase, at location: CGPoint) -> (windows: [OwnWindow], generation: UInt) {
            (phase == .began ? ownWindows.filter { $0.rect.contains(location) } : [], ownWindowsGeneration)
        }

        /// The windows of MarSpace kept changing while the window server was asked: the gesture and its momentum go to the
        /// app, no state of an earlier gesture moves columns
        mutating func leaveToApp() -> Outcome {
            let verdict = gesture.leaveToApp()
            return Outcome(verdict: verdict, before: heldBack.carryOut(verdict, of: nil), columns: 0, needsTap: needsTap)
        }
    }

    /// What becomes of a scroll event, and what to do about it
    struct Outcome: Sendable {
        let verdict: ColumnScrollGesture.Verdict
        /// The app gets these events first, they were kept back
        let before: [EventCopy]
        /// The screen moves by as many columns (negative: to the left)
        let columns: Int
        /// The app is asked (see ``Shared/answer(_:_:)``)
        var asks: SwipeUserQuestion? = nil
        /// The gesture was over before the app answered: it stays with the app
        var isUnanswered = false
        /// See ``Shared/needsTap``
        let needsTap: Bool

        /// The app gets the events that were kept back, then this one, or none of them
        /// - Parameter post: gives the app an event, at the point of the event stream where this one is
        /// - Returns: whether the app gets this event too
        func deliver(_ post: (EventCopy) -> Void) -> Bool {
            for event in before { post(event) }
            return verdict.isForApp
        }
    }

    /// `CGEvent` isn't `Sendable`: a copy that nobody else has, used by one owner at a time (the state under the lock,
    /// then the thread of the tap)
    struct EventCopy: @unchecked Sendable {
        let event: CGEvent

        init?(_ event: CGEvent) {
            guard let copy = event.copy() else { return nil }
            self.event = copy
        }
    }

    /// Who uses a sideways swipe at the place of a gesture
    struct SwipeUserQuestion: Sendable, Equatable {
        let id: UInt
        /// Top left origin
        let location: CGPoint
        var answer = ColumnScrollGesture.SwipeUser.unknown
    }

    struct OwnWindow: Sendable, Equatable {
        let number: Int
        /// Top left origin
        let rect: Rect
    }

    static let shared = Mutex(Shared())

    /// Created once, used by the callback on the thread of the tap too (to enable it again after macOS disabled it).
    /// `CFMachPort` isn't `Sendable`: it's used only under the lock
    private static let tap = Mutex<CFMachPort?>(nil)

    /// The tap is enabled while it's needed (see ``Shared/needsTap``): the scroll events of the other workspaces don't go
    /// through MarSpace. Both the main actor and the thread of the tap change that: the last one here sees the latest state
    fileprivate static func updateTap() {
        tap.withLock { tap in
            guard let tap else { return }
            let isNeeded = shared.withLock { $0.needsTap }
            if CGEvent.tapIsEnabled(tap: tap) == isNeeded { return }
            if isNeeded { shared.withLock { $0.forgetGesture() } }
            CGEvent.tapEnable(tap: tap, enable: isNeeded)
        }
    }

    /// macOS disabled the tap
    fileprivate static func tapWasDisabled() {
        shared.withLock { $0.forgetGesture() }
        updateTap()
    }

    /// Asks the app under the mouse, not on the thread of the tap: the app may be busy
    fileprivate static func ask(_ question: SwipeUserQuestion) {
        Task.startUnstructured {
            let user: ColumnScrollGesture.SwipeUser = await sidewaysSwipeUse(at: question.location) == nil ? .columns : .app
            shared.withLock { $0.answer(question, user) }
        }
    }

    /// Starts the event tap, disabled until a monitor shows a scrolling workspace (see ``update()``)
    @MainActor
    static func start() {
        guard !isUnitTest else { return }
        let isCreated = tap.withLock { tap in
            guard tap == nil else { return false }
            let mask = CGEventMask(1) << CGEventMask(CGEventType.scrollWheel.rawValue)
            tap = unsafe CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: scrollEventTapCallback,
                userInfo: nil,
            )
            guard let tap else {
                perfLogger.error("Can't create the event tap for the trackpad: no accessibility permission?")
                return false
            }
            CGEvent.tapEnable(tap: tap, enable: false)
            return true
        }
        guard isCreated else { return }
        let thread = Thread {
            let isAdded = TrackpadColumnScrolling.tap.withLock { tap in
                guard let tap, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                return true
            }
            if isAdded { CFRunLoopRun() }
        }
        thread.name = "MarSpace trackpad scrolling"
        thread.qualityOfService = .userInteractive
        thread.start()
        // The windows of MarSpace that take the gestures: where they are, whether they are on the screen
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    // Not the windows that let the mouse through: the focus border moves with every focus change
                    if window?.ignoresMouseEvents == false { update() }
                }
            }
        }
        update()
    }

    /// After every layout: which monitors show a scrolling workspace. The tap is enabled only while one does, the scroll
    /// events of the other workspaces don't go through MarSpace. Nothing is taken while MarSpace is disabled, or on a
    /// monitor that shows the Space of a window in macOS fullscreen (see ``MonitorSpace``: a column that got the focus
    /// would leave it)
    @MainActor
    static func update() {
        guard tap.withLock({ $0 != nil }) else { return }
        let workspaces = config.trackpadScrollsColumns && EngineState.shared.isEnabled
            ? globalUnsortedMonitorInfos.filter { $0.space == .desktop }.map(\.visibleWorkspace)
                .filter { $0.rootTilingContainer.layout == .scrolling }
            : []
        let screens = workspaces.map(\.workspaceMonitorInfo.rect)
        let excluded = workspaces.flatMap { $0.floatingWindows.compactMap(\.observedFrame) }
        // Not the windows that let the mouse through: the focus border covers the focused column
        let own = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents }
            .map { OwnWindow(number: $0.windowNumber, rect: $0.frame.withYAxisFlipped) }
        let modifiers = config.trackpadScrollModifiers
        let isReversed = config.reversesTrackpadScrollDirection
        let changed = shared.withLock { shared in
            defer { (shared.screens, shared.excluded, shared.ownWindows, shared.modifiers, shared.isReversed) = (screens, excluded, own, modifiers, isReversed) }
            return shared.screens.isEmpty != screens.isEmpty
        }
        if changed { updateTap() }
    }

    /// On the thread of the tap
    fileprivate static func handle(_ event: CGEvent) -> Outcome {
        let scrollPhase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentumPhase = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let phase: ColumnScrollGesture.Phase = switch (scrollPhase, momentumPhase) {
            case (_, 1...): .momentum
            case (1, _), (128, _): .began // kCGScrollPhaseBegan, kCGScrollPhaseMayBegin
            case (2, _): .changed
            case (4, _), (8, _): .ended // kCGScrollPhaseEnded, kCGScrollPhaseCancelled
            default: .none
        }
        let dx = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
        let dy = event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        let location = event.location
        let modifiers = event.flags.intersection([.maskAlternate, .maskCommand, .maskControl, .maskShift])
        // At the beginning of a gesture over a window of MarSpace, the window server tells whether it's in front there (the
        // settings window behind the windows of another app would take the gestures over most of the screen). Asked
        // outside the lock: the main actor writes the state meanwhile
        for _ in 0 ..< 3 {
            let (own, generation) = shared.withLock { $0.ownWindowsToAsk(phase, at: location) }
            let inFront = !own.isEmpty && isOwnWindowInFront(at: location, ownWindowNumbers: own.lazy.map(\.number))
            let result = shared.withLock {
                $0.handle(
                    phase, dx: dx, dy: dy, at: location, modifiers: modifiers, isContinuous: isContinuous,
                    ownWindowsGeneration: generation, isOwnWindowInFront: inFront, copy: EventCopy(event),
                )
            }
            if let result { return result }
        }
        return shared.withLock { $0.leaveToApp() } // The windows of MarSpace keep changing (one is being dragged)
    }

    /// The columns of the workspace under the mouse move: its most recent window and the windows next to it, like `focus`
    @MainActor
    fileprivate static func moveColumns(_ columns: Int, at location: CGPoint) async {
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        try? await runLightSession(.trackpadScroll, token) {
            let root = location.monitorApproximation.visibleWorkspace.rootTilingContainer
            guard root.layout == .scrolling else { return }
            guard case .cmd(let focus) = Action.focus(columns < 0 ? .left : .right).command else { return }
            for _ in 0 ..< abs(columns) {
                guard let window = root.mostRecentWindowRecursive else { return }
                _ = await focus.run(CmdEnv.defaultEnv.withWindowId(window.windowId), .emptyStdin)
            }
        }
    }
}

private func scrollEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    _: UnsafeMutableRawPointer?,
) -> Unmanaged<CGEvent>? {
    switch type {
        case .scrollWheel:
            let outcome = TrackpadColumnScrolling.handle(event)
            if let question = outcome.asks { TrackpadColumnScrolling.ask(question) }
            if outcome.isUnanswered { perfLogger.error("a gesture was over before the app told who uses its swipes: the app got it") }
            if outcome.columns != 0 {
                let location = event.location
                Task.startUnstructured { @MainActor in await TrackpadColumnScrolling.moveColumns(outcome.columns, at: location) }
            }
            let isForApp = outcome.deliver { unsafe $0.event.tapPostEvent(proxy) }
            if !outcome.needsTap { TrackpadColumnScrolling.updateTap() } // The gesture that it waited for is over
            return unsafe isForApp ? Unmanaged.passUnretained(event) : nil
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS disables a tap that was too slow. It's enabled again if a monitor still shows a scrolling workspace
            TrackpadColumnScrolling.tapWasDisabled()
            return unsafe Unmanaged.passUnretained(event)
        default:
            return unsafe Unmanaged.passUnretained(event)
    }
}

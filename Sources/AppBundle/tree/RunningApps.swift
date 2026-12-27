import AppKit
import Common

/// The apps that macOS runs and what changes about them, without asking Launch Services in the refresh sessions.
///
/// A property of an `NSRunningApplication` is a round trip to Launch Services, once per instance and turn of the run loop
/// (also `processIdentifier` and `localizedName`), and `NSWorkspace.runningApplications` gives new instances every time.
/// Asking the 150 processes of a login session for their `activationPolicy` blocked the main thread for 4 to 11 ms in
/// every refresh session: more than everything else that a session does on the main thread.
///
/// An instance that is key-value observed gets its changes pushed, reading the observed properties costs nothing. So one
/// instance per app is kept and observed, and so is the list of the running apps. Nothing is polled.
@MainActor
enum RunningApps {
    private static var apps: [pid_t: RunningApp] = [:]
    private static var listObservation: NSKeyValueObservation? = nil
    private static var frontmostObservation: NSKeyValueObservation? = nil
    /// See ``frontmost``. Key-value observed: `NSWorkspace.frontmostApplication` is a new instance every time, and its
    /// pid a round trip to Launch Services (in every refresh session: the native focus is read first)
    private static var observedFrontmost: RunningApp? = nil

    /// An observed property of an app changed (its name is passed). Set when MarSpace is ready for refresh sessions
    static var onChange: (@MainActor (RunningApp, _ property: String) -> Void)? = nil

    /// The apps with a Dock icon: the apps whose windows are managed
    static var regular: [RunningApp] {
        startObserving()
        return apps.values.filter { $0.nsApp.activationPolicy == .regular && !$0.nsApp.isTerminated }
    }

    /// The app that gets the key events
    static var frontmost: RunningApp? {
        startObserving()
        if let observedFrontmost, !observedFrontmost.nsApp.isTerminated { return observedFrontmost }
        observedFrontmost = NSWorkspace.shared.frontmostApplication.flatMap(get)
        return observedFrontmost
    }

    /// Which app has the keyboard focus and which app had it before. Unlike ``frontmost``, an app that quit since is kept
    /// (it passed the focus on by quitting) and MarSpace itself counts
    static var frontmostHistory: FrontmostHistory {
        startObserving()
        return _frontmostHistory
    }
    private static var _frontmostHistory = FrontmostHistory()

    static func isRunning(pid: pid_t) -> Bool {
        startObserving()
        return apps[pid].map { !$0.nsApp.isTerminated } ?? false
    }

    /// The observed instance of the app.
    ///
    /// - Parameter nsApp: any instance of the app, e.g. the one of a notification. An app that isn't known yet (its
    ///   notification came before the change of the list) is observed from now on
    /// - Returns: nil for MarSpace itself, for an app that quit, and for a process without a pid
    @discardableResult
    static func get(_ nsApp: NSRunningApplication) -> RunningApp? {
        startObserving()
        let pid = nsApp.processIdentifier
        if pid <= 0 || pid == myPid { return nil }
        // The pid of an app that quit can be reused
        if let existing = apps[pid], !existing.nsApp.isTerminated { return existing }
        if nsApp.isTerminated { return nil } // Nothing would forget it
        let app = RunningApp(nsApp, pid: pid)
        apps[pid] = app
        return app
    }

    /// Idempotent
    private static func startObserving() {
        guard listObservation == nil else { return }
        // First the observation, then the list: an app that is launched in between is in one of them
        listObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) { _, change in
            let kind = change.kind
            let launched = kind == .insertion ? change.newValue ?? [] : []
            Task.startUnstructured { @MainActor in
                switch kind {
                    case .insertion: for nsApp in launched { get(nsApp) }
                    // Normally gone already: an app is forgotten when its `isTerminated` changes
                    case .removal: apps = apps.filter { !$0.value.nsApp.isTerminated }
                    default: sync() // The list was replaced
                }
            }
        }
        frontmostObservation = NSWorkspace.shared.observe(\.frontmostApplication, options: [.new]) { _, change in
            let frontmost = change.newValue.flatMap { $0 }
            let pid = frontmost?.processIdentifier // Once per activation
            Task.startUnstructured { @MainActor in
                // Before the app is known, e.g. MarSpace itself (nil): asked again when it's read
                observedFrontmost = frontmost.flatMap(get)
                // No frontmost app for a moment (e.g. the frontmost app quit): the history goes on with the next one
                if let pid { _frontmostHistory = _frontmostHistory.changed(to: pid, at: .now) }
            }
        }
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier { _frontmostHistory = FrontmostHistory(pid: pid) }
        sync()
    }

    /// The apps of `running` are known, all others are forgotten
    static func sync(with running: [NSRunningApplication] = NSWorkspace.shared.runningApplications) {
        startObserving()
        var pids: Set<pid_t> = []
        for nsApp in running {
            if let app = get(nsApp) { pids.insert(app.pid) }
        }
        let running = pids
        apps = apps.filter { running.contains($0.key) && !$0.value.nsApp.isTerminated }
    }

    fileprivate static func forget(_ app: RunningApp) {
        if apps[app.pid] === app { apps[app.pid] = nil }
    }
}

/// The app that has the keyboard focus of macOS, and the app that had it before. See ``RunningApps/frontmostHistory``
struct FrontmostHistory: Equatable {
    /// The last app that macOS made frontmost, even if it quit since. nil until one is known
    var pid: pid_t? = nil
    /// The app that had the focus before ``pid``
    var previousPid: pid_t? = nil
    /// When ``previousPid`` passed the focus to ``pid``
    var changedAt: ContinuousClock.Instant? = nil

    func changed(to newPid: pid_t, at instant: ContinuousClock.Instant) -> Self {
        newPid == pid ? self : Self(pid: newPid, previousPid: pid, changedAt: instant)
    }

    /// The one that had the focus before that app, which has it or gets it in a moment
    func app(before pid: pid_t) -> pid_t? { self.pid == pid ? previousPid : self.pid }

    /// The app gave the focus to another app at most `interval` ago
    func passedTheFocusOn(_ pid: pid_t, within interval: Duration, now: ContinuousClock.Instant = .now) -> Bool {
        previousPid == pid && changedAt.map { now - $0 <= interval } == true
    }
}

extension NSRunningApplication {
    /// The app gets the keyboard, and its main window comes to the front, not all of them. macOS does it later, and doesn't tell if it refuses.
    ///
    /// macOS wants to know from which app this one takes over, and `activate(options:)` says "from MarSpace". While a window of MarSpace is open and
    /// MarSpace isn't in front anymore, macOS ignores that: the workspace of the app was shown, and the keys still went to the app before. So the app
    /// takes over from itself, which is right whichever app is in front, also when that changes at this moment.
    ///
    /// Tried on macOS 27.2.1 on 2026-12-27, from an app of its own with such a window. Naming the app itself worked 22 of 22 times: with another app in front, with the
    /// asking one in front, twice in a row to two apps, and right after the app in front had quit. `activate(options:)` worked 6 of 22 times. Naming the app in front failed
    /// when two requests followed each other at once: it was still the asking one
    ///
    /// - Parameter activate: the system call
    func bringToTheFront(
        activate: (_ app: NSRunningApplication, _ takesOverFrom: NSRunningApplication) -> Void = { $0.activate(from: $1, options: []) },
    ) {
        activate(self, self)
    }
}

/// An app that macOS runs. See ``RunningApps``
@MainActor
final class RunningApp {
    /// Key-value observed: reading `activationPolicy`, `isHidden` and `isTerminated` costs nothing, and they are up to
    /// date. Its other properties are a round trip to Launch Services: not in a refresh session
    nonisolated let nsApp: NSRunningApplication
    nonisolated let pid: pid_t
    private(set) lazy var bundleId: String? = nsApp.bundleIdentifier
    private var observations: [NSKeyValueObservation] = []

    fileprivate init(_ nsApp: NSRunningApplication, pid: pid_t) {
        self.nsApp = nsApp
        self.pid = pid
        observations = [
            observe(\.activationPolicy, "activationPolicy"),
            observe(\.isHidden, "isHidden"),
            observe(\.isTerminated, "isTerminated"),
        ]
    }

    /// The observations end before the instance is released: an NSRunningApplication that is deallocated with
    /// observations on it crashes (the instance of an app that quit, which nothing else holds anymore)
    isolated deinit {
        for observation in observations { observation.invalidate() }
    }

    private func observe(_ keyPath: KeyPath<NSRunningApplication, some Any>, _ property: String) -> NSKeyValueObservation {
        nsApp.observe(keyPath) { [weak self] _, _ in
            Task.startUnstructured { @MainActor in self?.didChange(property) }
        }
    }

    private func didChange(_ property: String) {
        if nsApp.isTerminated { RunningApps.forget(self) }
        RunningApps.onChange?(self, property)
    }
}

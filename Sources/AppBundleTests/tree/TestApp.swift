@testable import AppBundle
import Common
import Foundation

final class TestApp: AbstractApp {
    let pid: Int32
    let rawAppBundleId: String?
    let execPath: String? = nil
    let name: String?
    let bundleUrl: URL?
    private let deadline: Duration
    /// The app of all tests that aren't about one. It answers at once, so only a busy main thread can make it late, and an app that misses its deadline once has no titles in all the tests
    /// that come after it: it has more time than any test takes. An app that hangs is one of the test's own
    @MainActor
    static let shared = TestApp(pid: 0, deadline: .seconds(60))

    /// Another app than ``shared``: every pid once at a time
    init(pid: Int32, name: String? = nil, bundleUrl: URL? = nil, deadline: Duration = .milliseconds(100)) {
        self.deadline = deadline
        self.pid = pid
        self.rawAppBundleId = "com.denizmaral.MarSpace.test-app"
        self.name = name ?? rawAppBundleId
        self.bundleUrl = bundleUrl
    }

    /// The apps that don't answer are those of this app, not of the engine that all tests share
    @MainActor private(set) lazy var answers = AppAnswers(
        pid: pid, engine: EngineState(), deadline: deadline, appName: { "test" }, probe: { _ in }, didRecover: {},
    )

    var _windows: [Window] = []
    var windows: [Window] {
        get { _windows }
        set {
            if let focusedWindow {
                check(newValue.contains(focusedWindow))
            }
            _windows = newValue
        }
    }

    private var _focusedWindow: Window? = nil
    var focusedWindow: Window? {
        get { _focusedWindow }
        set {
            if let window = newValue {
                check(windows.contains(window))
            }
            _focusedWindow = newValue
        }
    }
    @MainActor func getFocusedWindow(_ cm: CancellationMode) -> Window? { _focusedWindow }

    @MainActor var windowsCountForTest: Int? = nil
    @MainActor func getAxWindowsCount(_ cm: CancellationMode) -> Int? { windowsCountForTest }

    /// false: it can't be asked
    @MainActor var takesQuitRequestsForTest = true
    @MainActor private(set) var quitRequestsForTest = 0
    @MainActor func askToQuit() -> Bool {
        quitRequestsForTest += 1
        return takesQuitRequestsForTest
    }

    /// Before the app answers with a title: e.g. it hangs
    @MainActor var beforeATitleForTest: (() async throws -> Void)? = nil

    @MainActor func title(of windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String? {
        guard let window = windows.first(where: { $0.windowId == windowId }) as? TestWindow else { return nil }
        window.titleReadsForTest += 1
        try await beforeATitleForTest?()
        return window.titleForTest ?? window.description
    }
}

extension AppAnswers {
    /// The process of the app exists all the time
    convenience init(
        pid: pid_t,
        engine: EngineState,
        deadline: Duration,
        appName: @escaping () -> String,
        now: @escaping () -> ContinuousClock.Instant = { .now },
        probe: @escaping (_ pause: Duration) -> Void,
        didRecover: @escaping () -> Void,
    ) {
        self.init(pid: pid, engine: engine, deadline: deadline, appName: appName, now: now, probe: probe, didRecover: didRecover, isAlive: { true }, end: {})
    }
}

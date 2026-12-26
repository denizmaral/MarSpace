import Common
import Foundation
import os

protocol AbstractApp: AnyObject, Hashable, AeroAny {
    var pid: Int32 { get }
    var rawAppBundleId: String? { get }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window?
    /// Whether the app answers in time
    @MainActor var answers: AppAnswers { get }
    /// Asks the app and waits for it, also while it doesn't answer in time: for what can't be decided without the title, and is
    /// decided only once (a window rule)
    @MainActor func title(of windowId: OpaqueWindowId, _ cm: CancellationMode) async throws -> String?
    /// The windows that the app lists. nil: it doesn't tell
    @MainActor func getAxWindowsCount(_ cm: CancellationMode) async throws -> Int?
    /// The app decides, like about a window (``Window/askToClose()``). false: it couldn't be asked
    @MainActor func askToQuit() -> Bool
    var name: String? { get }
    var execPath: String? { get }
    var bundleUrl: URL? { get }
}

extension AbstractApp {
    static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.pid == rhs.pid {
            check(lhs === rhs)
            return true
        } else {
            check(lhs !== rhs)
            return false
        }
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(pid)
    }
}

extension AbstractApp {
    /// For a list, which goes on without the titles that the app doesn't answer in time (see ``AppAnswers/answerEach(of:_:)``)
    @MainActor
    func titles(of windowIds: [OpaqueWindowId]) async throws -> [OpaqueWindowId: String] {
        let start = ContinuousClock.now
        let app = MainActorRef(self)
        let titles = try await answers.answerEach(of: windowIds) { try await app.value.title(of: $0, .cancellable) ?? "" }
        let duration = ContinuousClock.now - start
        let message = "titles of \(name ?? "pid \(pid)"): ms=\(duration.milliseconds) asked=\(windowIds.count) answered=\(titles.count)"
        if duration > answers.deadline { // As long as a session waits for one app at most
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
        return titles
    }
}

extension Window {
    var macAppUnsafe: MacApp { app as! MacApp }
}

import AppKit
import Common

/// A MarSpace that ends because another one runs. It never becomes an app with an item in the menu bar: it leads to the one that runs
struct RefusedCopy: Equatable {
    struct Copy: Equatable {
        let app: URL
        let version: String?
    }

    enum Answer: Equatable {
        /// macOS doesn't know the one that runs as an app (it has just started)
        case nothing
        /// The same app was started twice: its window comes, as when the user opens it again
        case show(URL)
        /// The user opened another copy, maybe a newer one, and would take the window of the running one for it
        case tell(title: String, text: String)
    }

    let own: Copy
    let running: Copy?

    var answer: Answer {
        guard let running else { return .nothing }
        if running.app.resolvingSymlinksInPath().path == own.app.resolvingSymlinksInPath().path { return .show(running.app) }
        return .tell(
            title: "\(aeroSpaceAppName) is already running",
            text: "\(running.name) is running, from “\(running.app.deletingLastPathComponent().path)”. Quit it before you open this copy (\(own.name)).",
        )
    }

    enum Outcome: Equatable {
        case unknownToMacOS
        case shown(Duration)
        case refused(String, Duration)
        /// - Parameter limit: how long it was waited for
        case noAnswer(Duration)
        case told
        case notTold(String)

        /// The user isn't led to the one that runs
        var isFailure: Bool {
            switch self {
                case .shown, .told: false
                case .unknownToMacOS, .refused, .noAnswer, .notTold: true
            }
        }

        var description: String {
            switch self {
                case .unknownToMacOS: "macOS doesn't know the one that runs as an app"
                case .shown(let duration): "macOS has opened the one that runs: ms=\(duration.milliseconds)"
                case .refused(let reason, let duration): "macOS doesn't open the one that runs: ms=\(duration.milliseconds) \(reason)"
                case .noAnswer(let limit): "macOS doesn't say whether it opened the one that runs: ms=\(limit.milliseconds)"
                case .told: "the user knows that another copy runs"
                case .notTold(let reason): "the user doesn't know that another copy runs: \(reason)"
            }
        }
    }

    typealias Open = @MainActor (_ app: URL) async throws -> Void
    typealias Tell = @MainActor (_ title: String, _ text: String) throws -> Void

    @MainActor
    func run(open: Open = { try await openApp($0, as: .running) }, tell: Tell = { try alertWithoutApp($0, $1) }) async -> Outcome {
        switch answer {
            case .nothing: return .unknownToMacOS
            case .tell(let title, let text):
                do {
                    try tell(title, text)
                    return .told
                } catch {
                    return .notTold(error.localizedDescription)
                }
            case .show(let app):
                let start = ContinuousClock.now
                do {
                    try await open(app)
                    return .shown(ContinuousClock.now - start)
                } catch {
                    return .refused(error.localizedDescription, ContinuousClock.now - start)
                }
        }
    }
}

extension RefusedCopy {
    init(besides running: pid_t) {
        self.init(
            own: Copy(app: Bundle.main.bundleURL),
            running: NSRunningApplication(processIdentifier: running)?.bundleURL.map(Copy.init(app:)),
        )
    }
}

extension RefusedCopy.Copy {
    init(app: URL) { self.init(app: app, version: Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) }

    fileprivate var name: String { version.map { "\(aeroSpaceAppName) \($0)" } ?? aeroSpaceAppName }
}

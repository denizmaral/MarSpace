import AppKit
import Common

/// A MarSpace that ends because another one runs. It never becomes an app with an item in the menu bar: it leads to the one that runs
struct RefusedCopy {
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

    typealias Open = @MainActor (_ app: URL) async throws -> Void
    typealias Tell = @MainActor (_ title: String, _ text: String) -> Void

    @MainActor
    func run(open: Open = { try await openApp($0, as: .running) }, tell: Tell = alertWithoutApp) async {
        switch answer {
            case .nothing: return
            case .tell(let title, let text): tell(title, text)
            case .show(let app):
                do {
                    try await open(app)
                } catch {
                    eprint("macOS doesn't open it: \(error.localizedDescription)")
                }
        }
    }
}

extension RefusedCopy {
    init(besides running: pid_t) {
        self.init(
            own: Copy(app: Bundle.main.bundleURL, version: aeroSpaceAppVersion),
            running: NSRunningApplication(processIdentifier: running)?.bundleURL.map(Copy.init(app:)),
        )
    }
}

extension RefusedCopy.Copy {
    init(app: URL) { self.init(app: app, version: Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) }

    fileprivate var name: String { version.map { "\(aeroSpaceAppName) \($0)" } ?? aeroSpaceAppName }
}

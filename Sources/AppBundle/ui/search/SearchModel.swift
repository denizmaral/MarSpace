import Common
import Observation

/// A search while it's open: what was typed, and which entry ↩ opens
@MainActor
@Observable
final class SearchModel {
    enum Scope {
        /// The windows and the workspaces
        case desk
        /// Also the settings, the shortcuts and the rules: ``WindowModel`` leads to them
        case everything(SettingsStore)
        /// What a shortcut or a rule can do
        /// - Parameters:
        ///   - mode: the mode whose keys are shown
        ///   - previous: what is to be replaced
        case actions(SettingsStore, ActionContext, mode: String, previous: Action?)

        /// In the empty field
        var prompt: String {
            switch self {
                case .desk: "Windows and workspaces"
                case .everything: "Windows, workspaces, shortcuts, settings"
                case .actions(_, .shortcut, _, _): "What should the shortcut do?"
                case .actions(_, .event, _, _): "What should happen?"
            }
        }

        /// Of a desk the best ones are enough. What can be done is also there to be looked through
        fileprivate var limit: Int {
            switch self {
                case .desk, .everything: 8
                case .actions: .max
            }
        }
    }

    var query = "" {
        didSet { if query != oldValue { chosen = nil } }
    }
    /// nil: the first one. By what it is, not by its index: the titles come while the list is there, and change the order
    private var chosen: Search.Target? = nil
    @ObservationIgnored let scope: Scope
    @ObservationIgnored private let desk: Desk
    /// nil: no window is shown, and no app is asked
    @ObservationIgnored private let titles: DeskTitlesWatch?
    @ObservationIgnored private let open: (Search.Target) -> Void

    /// - Parameter open: the search is over
    init(_ scope: Scope, desk: Desk = .shared, open: @escaping (Search.Target) -> Void) {
        (self.scope, self.desk, self.open) = (scope, desk, open)
        if case .actions(_, _, _, let previous) = scope {
            titles = nil
            chosen = previous.map(Search.Target.action)
        } else {
            titles = desk.watchTitles()
        }
    }

    var found: [Search.Entry] {
        let start = ContinuousClock.now
        let search = switch scope {
            case .desk: Search(desk.picture, titles: desk.titles, recent: desk.recentWindows)
            case .everything(let store): Search(desk.picture, titles: desk.titles, recent: desk.recentWindows, store.settings)
            case .actions(let store, let context, let mode, let previous):
                Search(
                    actionsFor: context, store.settings, workspaces: desk.picture.workspaces.map(\.name),
                    keys: context == .shortcut ? store.compiled.shortcuts.chords(ofActionsInMode: mode) : [:], previous: previous,
                )
        }
        var found = search.found(by: query, limit: scope.limit)
        if found.isEmpty, case .actions = scope, let command = Search.Entry(commandLine: query) { found = [command] }
        log(ContinuousClock.now - start, found: found.count)
        return found
    }

    func chosen(of found: [Search.Entry]) -> Search.Entry? { found.first { $0.target == chosen } ?? found.first }

    func choose(_ entry: Search.Entry) { chosen = entry.target }

    /// Down is 1, up is -1. After the last one comes the first one
    func step(_ by: Int) {
        let found = found
        guard let index = found.firstIndex(where: { $0.target == chosen(of: found)?.target }) else { return }
        chosen = found.get(wrappingIndex: index + by)?.target
    }

    func openChosen() {
        if let entry = chosen(of: found) { open(entry) }
    }

    func open(_ entry: Search.Entry) { open(entry.target) }

    /// It runs for every key that is typed, on the main actor: at most half of a frame of a display with 120 Hz, the rest is for
    /// drawing what was found. What it takes: `dev-docs/window-architecture.md`, "Measured"
    private static let budget: Duration = .milliseconds(4)

    private func log(_ duration: Duration, found count: Int) {
        let message = "search: us=\(Int(duration / .microseconds(1))) letters=\(query.count) found=\(count) titles=\(desk.titles.count)"
        if duration > Self.budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }
}

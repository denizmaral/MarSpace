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
    }

    var query = "" {
        didSet { if query != oldValue { chosen = nil } }
    }
    /// nil: the first one. By what it is, not by its index: the titles come while the list is there, and change the order
    private var chosen: Search.Target? = nil
    @ObservationIgnored private let scope: Scope
    @ObservationIgnored private let desk: Desk
    @ObservationIgnored private let titles: DeskTitlesWatch
    @ObservationIgnored private let open: (Search.Target) -> Void
    private static let limit = 8

    /// - Parameter open: the search is over
    init(_ scope: Scope, desk: Desk = .shared, open: @escaping (Search.Target) -> Void) {
        (self.scope, self.desk, self.open) = (scope, desk, open)
        titles = desk.watchTitles()
    }

    var found: [Search.Entry] {
        let start = ContinuousClock.now
        let search = switch scope {
            case .desk: Search(desk.picture, titles: desk.titles, recent: desk.recentWindows)
            case .everything(let store): Search(desk.picture, titles: desk.titles, recent: desk.recentWindows, store.settings)
        }
        let found = search.found(by: query, limit: Self.limit)
        log(ContinuousClock.now - start)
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

    /// It runs for every key that is typed, on the main actor: it may take a quarter of a frame, like the pictures of the desk
    private static let budget: Duration = .milliseconds(4)

    private func log(_ duration: Duration) {
        let message = "search: us=\(Int(duration / .microseconds(1))) letters=\(query.count) titles=\(desk.titles.count)"
        if duration > Self.budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }
}

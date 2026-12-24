import AppKit
import Common

/// What can be found, and in which order it's shown: a value, made when the user types. The dialog of the window and the panel over all apps
/// show the same one, the panel only what is on the desk
struct Search {
    enum Target: Hashable {
        case window(OpaqueWindowId)
        case workspace(String)
        case setting(SettingItem)
        /// Not by its keys: two shortcuts can have the same ones
        case shortcut(IdentifiedList<Settings.Shortcut>.ID)
        case rule(IdentifiedList<Settings.WindowRule>.ID)
    }

    enum Face: Equatable {
        case app(URL)
        case workspace(String)
        case symbol(String)
    }

    struct Entry: Identifiable {
        let target: Target
        let face: Face
        let title: String
        /// Beside the title: more of its name
        var subtitle = ""
        /// Where it is
        let place: String
        fileprivate let names: [String]
        /// The names and what else finds it: where it is, its note
        fileprivate let text: String

        var id: Target { target }

        fileprivate init(_ target: Target, _ face: Face, title: String, subtitle: String = "", place: String, shortName: String? = nil, words: String = "") {
            (self.target, self.face, self.title, self.subtitle, self.place) = (target, face, title, subtitle, place)
            names = [title, subtitle, shortName ?? ""].filter { !$0.isEmpty }.map(\.folded)
            text = (names + [place.folded, words.folded]).joined(separator: " ")
        }
    }

    /// How well an entry fits what was typed, the best first. Letters in the middle of a word come last: hardly anybody means them
    private enum Fit: Int, Comparable {
        case isTheName, beginsTheName, beginsWordsOfTheName, beginsWords, isInside

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private let entries: [Entry]
    /// What is shown before anything is typed
    private let suggestions: [Entry]

    /// - Parameter query: nothing typed yet: the windows, the last used one first. Each word has to be in the entry
    func found(by query: String, limit: Int) -> [Entry] {
        let query = query.folded.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return Array(suggestions.prefix(limit)) }
        let words = query.split(separator: " ").map(String.init)
        let fitting = entries.enumerated().compactMap { index, entry in Self.fit(entry, query, words).map { (fit: $0, index: index, entry: entry) } }
        return fitting.sorted { ($0.fit, $0.index) < ($1.fit, $1.index) }.prefix(limit).map(\.entry)
    }

    private static func fit(_ entry: Entry, _ query: String, _ words: [String]) -> Fit? {
        if entry.names.contains(query) { return .isTheName }
        if entry.names.contains(where: { $0.hasPrefix(query) }) { return .beginsTheName }
        guard words.allSatisfy(entry.text.contains) else { return nil }
        if beginEach(words, in: entry.names) { return .beginsWordsOfTheName }
        return beginEach(words, in: [entry.text]) ? .beginsWords : .isInside
    }

    /// Each of the words begins one of the texts' words
    private static func beginEach(_ words: [String], in texts: [String]) -> Bool {
        let begun = texts.flatMap { $0.split { !$0.isLetter && !$0.isNumber } }
        return words.allSatisfy { word in begun.contains { $0.hasPrefix(word) } }
    }
}

extension String {
    /// "Écran" is found by "ecran"
    fileprivate var folded: String { folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

extension Search {
    /// The windows and the workspaces
    /// - Parameter recent: the windows, the last used one first. Before anything is typed, the one that has the focus isn't offered: ↩ goes back to
    ///   the one before
    init(_ picture: DeskPicture, titles: [OpaqueWindowId: String], recent: [OpaqueWindowId]) {
        let rank = Dictionary(recent.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let windows = picture.workspaces.flatMap { workspace in workspace.windows.map { (window: $0, workspace: workspace) } }
            .enumerated().sorted { (rank[$0.element.window.id] ?? .max, $0.offset) < (rank[$1.element.window.id] ?? .max, $1.offset) }.map(\.element)
        let focused = picture.focusedWorkspace?.frontToBack.first
        let ofWindows = windows.map { window, workspace in
            Entry(
                .window(window.id), window.appBundleUrl.map(Face.app) ?? .symbol("macwindow"),
                title: window.appName ?? "Window", subtitle: titles[window.id] ?? "", place: workspace.name, words: "workspace \(workspace.name)",
            )
        }
        entries = ofWindows + picture.workspaces.map { workspace in
            let apps = workspace.windows.compactMap(\.appName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            return Entry(.workspace(workspace.name), .workspace(workspace.name), title: "Workspace \(workspace.name)", place: apps.joined(separator: ", "), shortName: workspace.name)
        }
        suggestions = ofWindows.filter { $0.target != focused.map(Target.window) }
    }

    /// Everything that the window leads to
    @MainActor
    init(_ picture: DeskPicture, titles: [OpaqueWindowId: String], recent: [OpaqueWindowId], _ settings: Settings) {
        let desk = Search(picture, titles: titles, recent: recent)
        suggestions = desk.suggestions
        entries = desk.entries + SettingItem.allCases.map { item in
            Entry(.setting(item), .symbol(item.section.place.symbol), title: item.title, place: item.section.place.title, words: "\(item.section.title) \(item.note ?? "")")
        } + settings.modes.flatMap { mode in
            zip(mode.shortcuts.ids, mode.shortcuts).map { id, shortcut in
                Entry(.shortcut(id), .symbol(WindowPlace.shortcuts.symbol), title: shortcut.actions.summary, place: KeyLabels.symbols(shortcut.chord))
            }
        } + zip(settings.windowRules.ids, settings.windowRules).map { id, rule in
            Entry(
                .rule(id), rule.condition.appBundleId.flatMap(AppCatalog.url(of:)).map(Face.app) ?? .symbol(WindowPlace.rules.symbol),
                title: rule.title, place: rule.actions.summary, words: WindowPlace.rules.title,
            )
        }
    }
}

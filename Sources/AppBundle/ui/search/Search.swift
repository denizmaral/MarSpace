import AppKit
import Common

/// What can be found, and in which order it's shown: a value, made when the user types. The dialog of the window and the panel over all apps
/// show the same one, the panel only what is on the desk. With another content the dialog is where one chooses what a shortcut or a rule does
struct Search {
    enum Target: Hashable {
        case window(OpaqueWindowId)
        case workspace(String)
        case setting(SettingItem)
        /// Not by its keys: two shortcuts can have the same ones
        case shortcut(IdentifiedList<Settings.Shortcut>.ID)
        case rule(IdentifiedList<Settings.WindowRule>.ID)
        case action(Action)
    }

    enum Face: Equatable {
        case app(URL)
        case workspace(String)
        case symbol(String)
    }

    struct Entry: Identifiable {
        let target: Target
        fileprivate(set) var face: Face
        let title: String
        /// Beside the title: more of its name
        var subtitle = ""
        /// Where it is, or the keys that do it
        let place: String
        /// Over it, in a list that has sections. Only the first one of a section has it
        fileprivate(set) var section: String? = nil
        fileprivate let names: [String]
        /// All that finds it: the names, where it is, its note
        fileprivate let texts: [(part: TypedWord.Part, text: String)]

        var id: Target { target }

        /// - Parameter heading: more names of where it is
        fileprivate init(
            _ target: Target, _ face: Face, title: String, subtitle: String = "", place: String, shortName: String = "", heading: String = "", note: String = "",
        ) {
            (self.target, self.face, self.title, self.subtitle, self.place) = (target, face, title, subtitle, place)
            let (title, subtitle, shortName) = (title.folded, subtitle.folded, shortName.folded)
            names = [title, subtitle, shortName].filter { !$0.isEmpty }
            texts = [(.name, "\(title) \(shortName)"), (.place, "\(place) \(heading)".folded), (.sentence, "\(subtitle) \(note.folded)")]
        }
    }

    /// How well an entry fits what was typed, the best first. Letters in the middle of a word come after all beginnings: hardly anybody means them
    private enum Fit: Comparable {
        case isTheName, beginsTheName, isWordsOfTheName, beginsWordsOfTheName, beginsWords, isInside
        /// What was typed isn't there, but a word that is close to it
        case mistyped(slips: Int, TypedWord.Extent, TypedWord.Part)
    }

    private let entries: [Entry]
    /// What is shown before anything is typed
    private let suggestions: [Entry]

    /// - Parameter query: nothing typed yet: the windows, the last used one first. Each word has to be in the entry
    func found(by query: String, limit: Int) -> [Entry] {
        let query = query.folded.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return Array(suggestions.prefix(limit)) }
        let words = query.split(separator: " ").map(String.init)
        var fits = entries.map { Self.fit($0, query, words) }
        // Whatever begins something wasn't mistyped
        if !fits.contains(where: { $0.map { $0 < .isInside } ?? false }) {
            let words = words.map(TypedWord.init)
            if words.contains(where: { $0.slipsAllowed(in: .name) > 0 }) {
                for index in entries.indices where fits[index] == nil { fits[index] = Self.fit(entries[index], mistyped: words) }
            }
        }
        let fitting = zip(fits, entries.indices).compactMap { fit, index in fit.map { (fit: $0, index: index) } }
        return fitting.sorted(by: <).prefix(limit).map { entries[$0.index] }
    }

    private static func fit(_ entry: Entry, _ query: String, _ words: [String]) -> Fit? {
        if entry.names.contains(query) { return .isTheName }
        if entry.names.contains(where: { $0.hasPrefix(query) }) { return .beginsTheName }
        guard words.allSatisfy({ word in entry.texts.contains { $0.text.contains(word) } }) else { return nil }
        let wordsOfTheName = Set(entry.names.flatMap(\.words))
        if words.allSatisfy({ wordsOfTheName.contains($0[...]) }) { return .isWordsOfTheName } // "workspace t": T, not all that one can go "to"
        if beginEach(words, in: entry.names) { return .beginsWordsOfTheName }
        return beginEach(words, in: entry.texts.map(\.text)) ? .beginsWords : .isInside
    }

    /// Each of the words begins one of the entry's words, but for its slips. The entry is as good as the worst of them
    private static func fit(_ entry: Entry, mistyped words: [TypedWord]) -> Fit? {
        let texts = entry.texts.map { (part: $0.part, words: $0.text.words) }
        var worst = (slips: 0, extent: TypedWord.Extent.wholeWord, part: TypedWord.Part.name)
        for word in words {
            let matches = texts.compactMap { text in
                word.closest(of: text.words, slips: word.slipsAllowed(in: text.part)).map { (slips: $0.slips, extent: $0.extent, part: text.part) }
            }
            guard let best = matches.min(by: <) else { return nil }
            worst = (worst.slips + best.slips, max(worst.extent, best.extent), max(worst.part, best.part))
        }
        return .mistyped(slips: worst.slips, worst.extent, worst.part)
    }

    /// Each of the words begins one of the texts' words
    private static func beginEach(_ words: [String], in texts: [String]) -> Bool {
        let begun = texts.flatMap(\.words)
        return words.allSatisfy { word in begun.contains { $0.hasPrefix(word) } }
    }
}

extension String {
    /// "Écran" is found by "ecran"
    fileprivate var folded: String { folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    fileprivate var words: [Substring] { split { !$0.isLetter && !$0.isNumber } }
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
                title: window.appName ?? "Window", subtitle: titles[window.id] ?? "", place: workspace.name, heading: "workspace \(workspace.name)",
            )
        }
        entries = ofWindows + picture.workspaces.map { workspace in
            Entry(.workspace(workspace.name), .workspace(workspace.name), title: "Workspace \(workspace.name)", place: workspace.appNames.joined(separator: ", "), shortName: workspace.name)
        }
        suggestions = ofWindows.filter { $0.target != focused.map(Target.window) }
    }

    /// Everything that the window leads to
    @MainActor
    init(_ picture: DeskPicture, titles: [OpaqueWindowId: String], recent: [OpaqueWindowId], _ settings: Settings) {
        let desk = Search(picture, titles: titles, recent: recent)
        suggestions = desk.suggestions
        entries = desk.entries + SettingItem.allCases.map { item in
            Entry(.setting(item), .symbol(item.section.place.symbol), title: item.title, place: item.section.place.title, heading: item.section.title, note: item.note ?? "")
        } + settings.modes.flatMap { mode in
            zip(mode.shortcuts.ids, mode.shortcuts).map { id, shortcut in
                Entry(.shortcut(id), .symbol(WindowPlace.shortcuts.symbol), title: shortcut.actions.summary, place: KeyLabels.symbols(shortcut.chord))
            }
        } + zip(settings.windowRules.ids, settings.windowRules).map { id, rule in
            Entry(
                .rule(id), rule.condition.appBundleId.flatMap(AppCatalog.url(of:)).map(Face.app) ?? .symbol(WindowPlace.rules.symbol),
                title: rule.title, place: rule.actions.summary, heading: WindowPlace.rules.title,
            )
        }
    }
}

extension Search {
    /// What a shortcut or a rule can do. Before anything is typed one of each kind, in sections; what is typed finds them by their values:
    /// "Focus left", "Go to workspace T"
    /// - Parameters:
    ///   - keys: what is on a key already
    ///   - previous: what is to be replaced. It stands for its kind, with all that is set
    @MainActor
    init(actionsFor context: ActionContext, _ settings: Settings, workspaces: [String], keys: [Action: KeyChord], previous: Action?) {
        let modes = settings.modes.map(\.name)
        func entry(_ action: Action, _ kind: ActionKind, title: String, hasKeys: Bool) -> Entry {
            Entry(
                .action(action), Face(action), title: title,
                place: hasKeys ? keys[action.withoutSwitches].map(KeyLabels.symbols) ?? "" : "", heading: kind.title, note: action.commandLine,
            )
        }
        var (suggestions, entries): ([Entry], [Entry]) = ([], [])
        for (section, kinds) in ActionKind.sections {
            for kind in kinds {
                let standard = previous.flatMap { ActionKind($0) == kind ? $0 : nil }
                    ?? kind.defaultAction(previous: previous, mode: modes.first ?? mainModeId, workspace: settings.workspaces.suggested, context: context)
                let named = kind.namedActions(modes: modes, workspaces: workspaces, context: context)
                var suggestion = entry(standard, kind, title: kind.title, hasKeys: named == nil)
                entries += named?.map { entry($0, kind, title: $0.summary, hasKeys: true) } ?? [suggestion]
                if named != nil { suggestion.face = .kind(of: standard) }
                suggestion.section = kind == kinds.first ? section : nil
                suggestions.append(suggestion)
            }
        }
        (self.suggestions, self.entries) = (suggestions, entries)
    }
}

extension Search.Face {
    /// The workspace that it's about, or its symbol
    init(_ action: Action) { self = action.workspace.map(Self.workspace) ?? .kind(of: action) }

    /// Not one of the workspaces: any
    fileprivate static func kind(of action: Action) -> Self { .symbol(action.symbol ?? WindowPlace.workspaces.symbol) }
}

extension Search.Entry {
    /// A command line that somebody typed who knows it
    @MainActor
    init?(commandLine: String) {
        let action = Action.custom(commandLine)
        guard case .cmd = action.command else { return nil }
        self.init(.action(action), .init(action), title: commandLine, place: "Command")
    }
}

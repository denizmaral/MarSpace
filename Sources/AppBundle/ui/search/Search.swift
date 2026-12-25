import AppKit
import Common

/// What can be found, and in which order it's shown: a value, made when the user types. The dialog of the window and the panel over all apps
/// show the same one, the panel what is on the desk and can be done there. With another content the dialog is where one chooses what a shortcut
/// or a rule does
struct Search {
    enum Target: Hashable {
        case window(OpaqueWindowId)
        case workspace(String)
        case setting(SettingItem)
        /// Not by its keys: two shortcuts can have the same ones
        case shortcut(IdentifiedList<Settings.Shortcut>.ID)
        case rule(IdentifiedList<Settings.WindowRule>.ID)
        case action(Action)
        /// What these keys do is done right away
        case binding(KeyChord)
        /// It's done right away. It has no keys
        case run(Action)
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
        /// Where it is
        let place: String
        /// Those that do it
        let keys: String
        /// Over it, in a list that has sections. Only the first one of a section has it
        fileprivate(set) var section: String? = nil
        fileprivate let names: [String]
        /// All that finds it: the names, where it is, its note
        let texts: [(part: TypedWord.Part, text: String)]
        /// What does the same, and finds it where a command line can be typed. nil: it isn't found by one
        fileprivate let commandLine: String?

        var id: Target { target }

        /// - Parameter heading: more names of where it is
        @MainActor
        fileprivate init(
            _ target: Target, _ face: Face, title: String, subtitle: String = "", place: String = "", keys: KeyChord? = nil,
            shortName: String = "", heading: String = "", note: String = "", commandLine: String? = nil,
        ) {
            (self.target, self.face, self.title, self.subtitle, self.place, self.commandLine) = (target, face, title, subtitle, place, commandLine)
            self.keys = keys.map(KeyLabels.symbols) ?? ""
            let (title, subtitle, shortName) = (title.folded, subtitle.folded, shortName.folded)
            names = [title, subtitle, shortName].filter { !$0.isEmpty }
            texts = [(.name, "\(title) \(shortName)"), (.place, "\(place) \(self.keys) \(heading)".folded), (.sentence, "\(subtitle) \(note.folded)")]
        }

        /// Something that can be done: found by what it does, by its kind and by its command line
        @MainActor
        fileprivate init(_ target: Target, _ actions: [Action], _ kind: ActionKind, title: String, keys: KeyChord?) {
            self.init(
                target, actions.first.map(Face.init) ?? .symbol(WindowPlace.shortcuts.symbol), title: title, keys: keys,
                heading: kind.title, note: actions.map(\.commandLine).joined(separator: " "), commandLine: actions.singleOrNil()?.commandLine,
            )
        }
    }

    /// How well an entry fits what was typed, the best first. Letters in the middle of a word come after all beginnings: hardly anybody means them
    private enum Fit: Comparable {
        case isTheName, isItsCommandLine, beginsTheName, isWordsOfTheName, beginsWordsOfTheName, beginsWords
        /// All of it can be run as it was typed, and no entry does just that
        case isACommandLine
        case isInside
        /// What was typed isn't there, but a word that is close to it
        case mistyped(TypedWord.Slips, TypedWord.Extent, TypedWord.Part)
    }

    private let entries: [Entry]
    /// What is shown before anything is typed
    private let suggestions: [Entry]
    /// Whether what is typed can also be a command line. One that nothing offers has no entry before it's typed
    private var takesCommandLines = false

    /// - Parameters:
    ///   - typed: nothing yet: the windows, the last used one first. Each word has to be in the entry
    ///   - prices: asked for if slips are looked for
    @MainActor
    func found(by typed: String, limit: Int, prices: @autoclosure () -> SlipPrices) -> [Entry] {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        let line = takesCommandLines ? typed : nil
        let query = typed.folded
        if query.isEmpty { return Array(suggestions.prefix(limit)) }
        let words = query.split(separator: " ").map(String.init)
        var entries = entries
        var fits = entries.map { Self.fit($0, line, query, words) }
        // Whatever begins something is meant as it was typed: neither as a command line nor as something else
        if !fits.contains(where: { $0.map { $0 <= .beginsWords } ?? false }) {
            if let line, let command = Entry(commandLine: line) {
                entries.append(command)
                fits.append(.isACommandLine)
            }
            let prices = prices()
            var words = typed.split(separator: " ").map { MistypedWord(TypedWord(String($0), prices)) }
            if words.contains(where: { $0.typed.slipsAllowed > 0 }) {
                for index in entries.indices where fits[index] == nil { fits[index] = Self.fit(entries[index], &words) }
            }
        }
        let fitting = zip(fits, entries.indices).compactMap { fit, index in fit.map { (fit: $0, index: index) } }
        return fitting.sorted(by: <).prefix(limit).map { entries[$0.index] }
    }

    private static func fit(_ entry: Entry, _ line: String?, _ query: String, _ words: [String]) -> Fit? {
        if entry.names.contains(query) { return .isTheName }
        if let line, entry.commandLine == line { return .isItsCommandLine }
        if entry.names.contains(where: { $0.hasPrefix(query) }) { return .beginsTheName }
        guard words.allSatisfy({ word in entry.texts.contains { $0.text.contains(word) } }) else { return nil }
        let wordsOfTheName = Set(entry.names.flatMap(\.words))
        if words.allSatisfy({ wordsOfTheName.contains($0[...]) }) { return .isWordsOfTheName } // "workspace t": T, not all that one can go "to"
        if beginEach(words, in: entry.names) { return .beginsWordsOfTheName }
        return beginEach(words, in: entry.texts.map(\.text)) ? .beginsWords : .isInside
    }

    /// Each of the words begins one of the entry's words, but for its slips. The entry is as good as the worst of them
    private static func fit(_ entry: Entry, _ words: inout [MistypedWord]) -> Fit? {
        let texts = entry.texts.map { (part: $0.part, words: $0.text.words) }
        var worst = (slips: TypedWord.Slips.none, extent: TypedWord.Extent.wholeWord, part: TypedWord.Part.name)
        for index in words.indices {
            let matches = texts.compactMap { text in
                words[index].closest(of: text.words).map { (slips: $0.slips, extent: $0.extent, part: text.part) }
            }
            guard let best = matches.min(by: <) else { return nil }
            worst = (worst.slips + best.slips, max(worst.extent, best.extent), max(worst.part, best.part))
        }
        return .mistyped(worst.slips, worst.extent, worst.part)
    }

    /// Each of the words begins one of the texts' words
    private static func beginEach(_ words: [String], in texts: [String]) -> Bool {
        let begun = texts.flatMap(\.words)
        return words.allSatisfy { word in begun.contains { $0.hasPrefix(word) } }
    }
}

extension String {
    /// "Écran" is found by "ecran"
    var folded: String { folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    fileprivate var words: [Substring] { split { !$0.isLetter && !$0.isNumber } }
}

extension Search {
    /// The windows and the workspaces
    /// - Parameters:
    ///   - recent: the windows, the last used one first. Before anything is typed, the one that has the focus isn't offered: ↩ goes back to
    ///     the one before
    ///   - keys: those that go to a workspace
    @MainActor
    init(_ picture: DeskPicture, titles: [OpaqueWindowId: String], recent: [OpaqueWindowId], keys: [Action: KeyChord] = [:]) {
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
            Entry(
                .workspace(workspace.name), .workspace(workspace.name), title: "Workspace \(workspace.name)", place: workspace.appNames.joined(separator: ", "),
                keys: keys[.workspace(workspace.name)], shortName: workspace.name,
            )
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
                Entry(.shortcut(id), .symbol(WindowPlace.shortcuts.symbol), title: shortcut.actions.summary, keys: shortcut.chord)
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
            Entry(.action(action), [action], kind, title: title, keys: hasKeys ? keys[action.withoutSwitches] : nil)
        }
        var (suggestions, entries): ([Entry], [Entry]) = ([], [])
        for (section, kinds) in ActionKind.sections {
            for kind in kinds {
                let standard = kind.standardAction(previous: previous, mode: modes.first ?? mainModeId, workspace: settings.workspaces.suggested, context: context)
                let isNamed = kind.hasNamedValues
                entries += kind.offeredActions(modes: modes, workspaces: workspaces, context: context, previous: previous)
                    .map { entry($0, kind, title: isNamed ? $0.summary : kind.title, hasKeys: true) }
                var suggestion = entry(standard, kind, title: kind.title, hasKeys: !isNamed)
                if isNamed { suggestion.face = .kind(of: standard) }
                suggestion.section = kind == kinds.first ? section : nil
                suggestions.append(suggestion)
            }
        }
        (self.suggestions, self.entries, takesCommandLines) = (suggestions, entries, true)
    }
}

extension Search {
    /// The desk, and what can be done there. Before anything is typed the last used windows are first, then the commands to look through: who
    /// forgot the keys of one finds them there. Those for a single workspace would fill the list, they are found by what is typed
    /// - Parameter mode: the one whose keys work now
    @MainActor
    init(
        _ picture: DeskPicture, titles: [OpaqueWindowId: String], recent: [OpaqueWindowId], _ shortcuts: ShortcutTable,
        modes: [String], mode: String, windowsAboveTheCommands: Int,
    ) {
        typealias Command = (actions: [Action], keys: KeyChord?)
        let keys = shortcuts.chords(ofActionsInMode: mode)
        let desk = Search(picture, titles: titles, recent: recent, keys: keys)
        let workspaces = picture.workspaces.map(\.name)
        let ofWorkspaces = Set(workspaces.compactMap { keys[.workspace($0)] }) // They are on the desk
        let bound = shortcuts.chords(inMode: mode) { _ in true }.filter { !ofWorkspaces.contains($0) }
            .compactMap { chord in shortcuts.winner(chord, inMode: mode).map { Command($0.actions, chord) } }
        let ofTheUser = Dictionary(grouping: bound) { $0.actions.first.map(ActionKind.init) }
        var (suggestions, entries) = (Array(desk.suggestions.prefix(windowsAboveTheCommands)), desk.entries)
        if !suggestions.isEmpty { suggestions[0].section = "Windows" }
        for (section, kinds) in ActionKind.sections + [("Other shortcuts", ActionKind.notOffered)] {
            var isFirst = true
            for kind in kinds where kind != .search { // The user is in it
                let bound = ofTheUser[kind] ?? []
                var offered: [Command] = []
                if kind.isOfferedOnTheDesk {
                    offered = kind.offeredActions(modes: modes.filter { $0 != mode }, workspaces: workspaces, context: .shortcut).map { action in
                        guard let keys = keys[action.withoutSwitches] else { return Command([action], nil) }
                        return bound.first { $0.keys == keys } ?? Command([action], keys) // What the user has set stands for it
                    }
                }
                for command in offered + bound.filter({ command in !offered.contains { $0.keys == command.keys } }) {
                    var entry = Entry(
                        command.keys.map(Target.binding) ?? .run(command.actions[0]), command.actions, kind, title: command.actions.summary, keys: command.keys,
                    )
                    entries.append(entry)
                    if command.actions.contains(where: { $0.workspace != nil }) { continue }
                    if isFirst { entry.section = section }
                    isFirst = false
                    suggestions.append(entry)
                }
            }
        }
        (self.suggestions, self.entries) = (suggestions, entries)
    }
}

extension ActionKind {
    /// Not all that a shortcut can do has to be there: a workspace is on the desk already, and a command line has to be written first
    fileprivate var isOfferedOnTheDesk: Bool { self != .workspace && self != .custom }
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

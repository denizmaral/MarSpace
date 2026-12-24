import Common
import Darwin

/// Whether all is fine: made from those who know it whenever a view reads it, stored nowhere. All it reads is observable, so the views
/// hear about a change
@MainActor
struct Health {
    enum Trouble: Hashable {
        case noPermission
        case settingsFile(SettingsFileNotice)
        /// - Parameter of: what it's about, as the window calls it
        case settings(SettingsProblem, of: String)
        case noAnswer(pid_t, app: String)

        /// It stays until the user does something. An app mostly answers again by itself
        var needsTheUser: Bool {
            switch self {
                case .noPermission, .settingsFile, .settings: true
                case .noAnswer: false
            }
        }

        var message: String {
            switch self {
                case .noPermission: "\(aeroSpaceAppName) needs your permission to move windows"
                case .settingsFile(let notice): notice.message
                case .settings(let problem, let name): "\(name): \(problem.reason)"
                case .noAnswer(_, let app): "\(app) doesn't answer. Its windows stay where they are until it does"
            }
        }
    }

    /// The user turned MarSpace on
    let isOn: Bool
    let troubles: [Trouble]
    /// What was checked and is fine
    let facts: [String]

    static func now(engine: EngineState = .shared, store: SettingsStore = .shared, desk: Desk = .shared, nameOfApp: (pid_t) -> String? = { MacApp.allAppsMap[$0]?.name }) -> Health {
        let troubles = troubles(engine, store, nameOfApp)
        let (problems, shortcuts, rules) = (store.compiled.problems, store.compiled.shortcuts.workingChords, store.compiled.runnableRules)
        let picture = desk.picture
        var facts: [String] = []
        if engine.mayControlWindows { facts.append("\(aeroSpaceAppName) may move windows") }
        if engine.isEnabled { // Otherwise no key does anything, no rule runs and no app is asked
            if shortcuts > 0, !problems.contains(where: \.place.isAboutShortcuts) { facts.append(shortcuts == 1 ? "The shortcut works" : "All \(shortcuts) shortcuts work") }
            if rules > 0, !problems.contains(where: \.place.isAboutRules) { facts.append(rules == 1 ? "The rule can run" : "All \(rules) rules can run") }
            if engine.appsWithoutAnswer.isEmpty { facts.append("Every app answers") }
        }
        facts.append("\(picture.monitors.count.counted("monitor")), \(picture.workspaces.count { !$0.windows.isEmpty }.counted("workspace")) with windows")
        return Health(isOn: engine.isEnabled, troubles: troubles, facts: facts)
    }

    /// For the menu bar item, which is drawn again after every session: without the facts
    static func needsTheUser(engine: EngineState = .shared, store: SettingsStore = .shared) -> Bool {
        troubles(engine, store) { _ in nil }.contains(where: \.needsTheUser)
    }

    private static func troubles(_ engine: EngineState, _ store: SettingsStore, _ nameOfApp: (pid_t) -> String?) -> [Trouble] {
        var troubles: [Trouble] = engine.mayControlWindows ? [] : [.noPermission]
        if let problem = store.fileProblem { troubles.append(.settingsFile(problem)) }
        troubles += store.compiled.problems.map { .settings($0, of: store.settings.name(of: $0.place)) }
        return troubles + engine.appsWithoutAnswer.sorted().map { .noAnswer($0, app: nameOfApp($0) ?? "An app") }
    }

    var title: String {
        if !troubles.isEmpty { return troubles.count.counted("problem") }
        return isOn ? "All fine" : "Off"
    }
}

extension Settings {
    @MainActor
    fileprivate func name(of place: SettingsPlace) -> String {
        switch place {
            case .workspace(let name): return "Workspace \(name)"
            case .workspaceShortcuts: return "The shortcuts of the workspaces"
            case .modes: return "The modes"
            case .automation(let event): return event.title
            case .windowRule(let id): return windowRules[id: id]?.title ?? "A rule"
            case .shortcut(let id):
                for mode in modes {
                    guard let shortcut = mode.shortcuts[id: id] else { continue }
                    let keys = KeyLabels.symbols(shortcut.chord)
                    return mode.name == mainModeId ? keys : "\(keys) in the \(mode.name) mode"
                }
                return "A shortcut"
        }
    }
}

extension SettingsPlace {
    fileprivate var isAboutShortcuts: Bool {
        switch self {
            case .shortcut, .workspaceShortcuts, .modes: true
            case .workspace, .windowRule, .automation: false
        }
    }

    fileprivate var isAboutRules: Bool {
        switch self {
            case .windowRule: true
            case .shortcut, .workspaceShortcuts, .modes, .workspace, .automation: false
        }
    }
}

extension Int {
    /// "1 monitor", "2 monitors"
    fileprivate func counted(_ noun: String) -> String { "\(self) \(noun)\(self == 1 ? "" : "s")" }
}

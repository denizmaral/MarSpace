/// A part of the settings that can't be compiled: e.g. an invalid custom command line, or a window title pattern that
/// isn't a regular expression. The part is left out, the rest works
struct SettingsProblem: Hashable, Sendable, CustomStringConvertible {
    let place: SettingsPlace
    /// The place in words, for `reload-config`: e.g. "Shortcuts › main › ctrl-alt-h"
    let location: String
    let message: String

    var description: String { "\(location): \(message)" }

    /// The message for the window. The parser of the commands marks it as an error, and lists below it what the command takes
    var reason: String {
        let line = message.firstLine
        return line.hasPrefix([String].errorMark) ? String(line.dropFirst([String].errorMark.count)) : line
    }
}

/// What a problem is about. A shortcut and a rule by their id: their index is another one once the list was sorted
enum SettingsPlace: Hashable, Sendable {
    case workspace(String)
    case shortcut(IdentifiedList<Settings.Shortcut>.ID)
    /// The generated ones, see ``Settings/WorkspaceShortcuts``
    case workspaceShortcuts
    case modes
    case windowRule(IdentifiedList<Settings.WindowRule>.ID)
    case automation(AutomationEvent)
}

/// When the actions of ``Settings/Automation`` run
enum AutomationEvent: CaseIterable, Identifiable, Sendable {
    case startup, focusChange, monitorChange, modeChange

    var id: Self { self }

    var title: String {
        switch self {
            case .startup: "When MarSpace starts"
            case .focusChange: "When the focus changes"
            case .monitorChange: "When the focused monitor changes"
            case .modeChange: "When the mode changes"
        }
    }

    var actions: WritableKeyPath<Settings.Automation, IdentifiedList<Action>> {
        switch self {
            case .startup: \.afterStartup
            case .focusChange: \.onFocusChanged
            case .monitorChange: \.onFocusedMonitorChanged
            case .modeChange: \.onModeChanged
        }
    }
}

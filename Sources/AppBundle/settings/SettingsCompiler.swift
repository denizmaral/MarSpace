import AppKit
import Common
import HotKey
import OrderedCollections

extension Settings {
    /// The runtime config. Actions go through the command parser of the engine (``Action/commandLine``)
    ///
    /// - Parameter keyForCharacter: the key that types a character, for the shortcuts of the workspaces. The keyboard layout
    ///   of macOS by default
    @MainActor
    func compile(
        keyForCharacter: @MainActor (String) -> Key? = { KeyLabels.key(typing: $0) },
    ) -> (config: Config, problems: [SettingsProblem], shortcuts: ShortcutTable) {
        var problems: [SettingsProblem] = []
        var config = Config()

        config.startAtLogin = general.startAtLogin
        config.updatePolicy = general.updates
        config.agentAccess = general.agentAccess
        config.focusFollowsMouse = general.focusFollowsMouse
        config.newWindowPlacement = general.newWindowPlacement
        config.newDialogOnHiddenWorkspace = general.newDialogOnHiddenWorkspace
        config.defaultWorkspaceLayout = general.defaultWorkspaceLayout
        config.defaultRootContainerLayout = general.defaultRootLayout == .scrolling ? .tiles : general.defaultRootLayout
        config.scrollingColumnWidth = CGFloat(general.scrollingColumnWidth.coerce(in: General.scrollingColumnWidthLimits.range)) / 100
        config.columnsFillTheScreen = general.columnsFillTheScreen
        config.centersFocusedColumn = general.centersFocusedColumn
        config.animatesScrolling = general.animateScrolling
        config.trackpadScrollsColumns = general.trackpadScrollsColumns
        config.trackpadScrollModifiers = switch general.trackpadScrollModifier {
            case nil: []
            case .option: .maskAlternate
            case .command: .maskCommand
            case .control: .maskControl
            case .shift: .maskShift
        }
        config.reversesTrackpadScrollDirection = general.reverseTrackpadScrollDirection
        config.defaultRootContainerOrientation = general.defaultRootOrientation
        config.enableNormalizationFlattenContainers = general.flattenContainers
        config.enableNormalizationOppositeOrientationForNestedContainers = general.oppositeOrientationForNestedContainers
        config.accordionPadding = general.accordionPadding.coerce(in: General.accordionPaddingLimits.range)
        config.automaticallyUnhideMacosHiddenApps = general.automaticallyUnhideMacosHiddenApps
        config.dragRearrangeDelay = .milliseconds(general.dragRearrangeDelay.coerce(in: General.dragRearrangeDelayLimits.range))

        config.gaps = appearance.gaps.runtimeGaps
        let border = appearance.focusBorder
        config.focusBorder = FocusBorder(
            enabled: border.isEnabled,
            color: border.color.runtimeColor,
            width: border.width.coerce(in: Appearance.FocusBorder.widthLimits.range),
            radius: border.radius.coerce(in: Appearance.FocusBorder.radiusLimits.range),
        )

        config.persistentWorkspaces = OrderedSet(workspaces.persistent.filter { name in
            guard case .failure(let message) = WorkspaceName.parse(name) else { return true }
            problems.append(.init(place: .workspace(name), location: "Workspaces › \(name)", message: message))
            return false
        })
        for assignment in workspaces.monitorAssignments {
            config.workspaceToMonitorForceAssignment[assignment.workspace] = assignment.monitors.compactMap { selector in
                let description = selector.runtimeDescription
                if description == nil {
                    problems.append(.init(
                        place: .workspace(assignment.workspace), location: "Workspaces › \(assignment.workspace)", message: "Invalid monitor name pattern",
                    ))
                }
                return description
            }
        }

        let modeNames = Set(modes.map(\.name))
        let shortcuts = shortcutTable(keyForCharacter, modeNames, &problems)
        for mode in modes { config.modes[mode.name] = Mode(bindings: shortcuts.bindings(ofMode: mode.name)) }

        for (index, rule) in windowRules.enumerated() {
            let location = (place: SettingsPlace.windowRule(windowRules.ids[index]), text: "Window rules › \(index + 1)")
            // A rule that was just added does nothing yet: it doesn't stop the next rules either
            guard rule.isComplete, let matcher = rule.condition.runtimeMatcher(location, &problems),
                  let commands = compileActions(rule.actions, location, &problems, modeNames)
            else { continue }
            config.onWindowDetected.append(WindowDetectedCallback(
                matcher: matcher, checkFurtherCallbacks: rule.checkFurtherRules, run: commands, ruleId: windowRules.ids[index],
            ))
        }

        let empty = Shell<any Command>.newCompound([], Shell<any Command>.seq)
        func compiled(_ event: AutomationEvent) -> Shell<any Command> {
            compileActions(automation[keyPath: event.actions], (.automation(event), "Automation › \(event.title)"), &problems, modeNames) ?? empty
        }
        config.afterStartupCommand = compiled(.startup)
        config.onFocusChanged = compiled(.focusChange)
        config.onFocusedMonitorChanged = compiled(.monitorChange)
        config.onModeChanged = compiled(.modeChange)

        if !modes.contains(where: { $0.name == mainModeId }) {
            problems.append(.init(place: .modes, location: "Shortcuts", message: "The '\(mainModeId)' mode is missing"))
        }
        return (config, problems, shortcuts)
    }
}

private typealias SettingsLocation = (place: SettingsPlace, text: String)

extension SettingsProblem {
    fileprivate init(_ location: SettingsLocation, _ message: String) {
        self.init(place: location.place, location: location.text, message: message)
    }
}

/// Actions run one after the other, like a list of command lines. Nil if one of them is invalid: the others alone might do
/// something else than intended (e.g. close the window that should have been moved first)
///
/// - Parameter modeNames: the modes of the settings. Switching to another one (e.g. a mode that was removed) would leave
///   the user without any shortcut: no mode, no bindings
@MainActor
private func compileActions(
    _ actions: some Collection<Action>,
    _ location: SettingsLocation,
    _ problems: inout [SettingsProblem],
    _ modeNames: Set<String>,
) -> Shell<any Command>? {
    var shells: [Shell<any Command>] = []
    for action in actions {
        if case .enterMode(let name) = action, !modeNames.contains(name) {
            problems.append(.init(location, "The '\(name)' mode doesn't exist"))
            continue
        }
        switch action.command {
            case .cmd(let shell): shells.append(shell)
            case .help: problems.append(.init(location, "'\(action.commandLine)' only prints a help text"))
            case .failure(let failure): problems.append(.init(location, failure.msg))
        }
    }
    return shells.count == actions.count ? .newCompound(shells, Shell<any Command>.seq) : nil
}

extension Settings.Appearance.Gaps {
    var runtimeGaps: Gaps {
        func gap(_ value: Int) -> Int { value.coerce(in: Self.limits.range) }
        return Gaps(
            inner: .init(vertical: gap(innerVertical), horizontal: gap(innerHorizontal)),
            outer: .init(left: gap(outerLeft), bottom: gap(outerBottom), top: gap(outerTop), right: gap(outerRight)),
            noneAroundSingleWindow: noneAroundSingleWindow,
        )
    }
}

extension BorderColor {
    fileprivate var runtimeColor: FocusBorderColor {
        switch self {
            case .solid(let color): .solid(color.value)
            case .gradient(let start, let end, let direction):
                .gradient(start: start.value, end: end.value, fromTopLeft: direction == .topLeftToBottomRight)
        }
    }
}

extension MonitorSelector {
    fileprivate var runtimeDescription: MonitorDescription? {
        switch self {
            case .main: .main
            case .secondary: .secondary
            case .number(let number): .sequenceNumber(number)
            case .nameMatching(let pattern): .pattern(pattern)
        }
    }
}

extension Settings.WindowCondition {
    fileprivate func runtimeMatcher(_ location: SettingsLocation, _ problems: inout [SettingsProblem]) -> WindowMatcher? {
        func regex(_ pattern: String?, _ name: String) -> CaseInsensitiveRegex?? {
            guard let pattern else { return .some(nil) }
            switch CaseInsensitiveRegex.new(pattern) {
                case .success(let regex): return .some(regex)
                case .failure(let message):
                    problems.append(.init(location, "\(name): \(message)"))
                    return nil
            }
        }
        guard let appName = regex(appNamePattern, "App name"), let windowTitle = regex(windowTitlePattern, "Window title") else { return nil }
        return WindowMatcher(
            appId: appBundleId,
            appNameRegexSubstring: appName,
            windowTitleRegexSubstring: windowTitle,
            workspace: workspace,
            duringStartup: duringStartup,
        )
    }
}

extension KeyChord.Modifiers {
    var eventFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }

    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }
}

/// The names of the keys in the CLI and in what `marspace config` prints, e.g. `ctrl-alt-period`: the keys of a US
/// keyboard. The window of MarSpace shows the keys of the keyboard layout of macOS (``KeyLabels``)
struct KeyNames {
    private let nameOfKey: [Key: String]

    static let standard = KeyNames()

    private init() {
        var nameOfKey: [Key: String] = [:]
        // Several names can stand for one key: the shortest, then alphabetically first
        for (name, key) in keyNotationToKeyCode.sorted(by: { ($0.key.count, $0.key) < ($1.key.count, $1.key) }) where nameOfKey[key] == nil {
            nameOfKey[key] = name
        }
        self.nameOfKey = nameOfKey
    }

    func name(_ key: Key) -> String { nameOfKey[key] ?? key.description }

    /// Modifiers in the order of the documentation: cmd, ctrl, alt, shift
    func notation(_ chord: KeyChord) -> String {
        var parts: [String] = []
        if chord.modifiers.contains(.command) { parts.append("cmd") }
        if chord.modifiers.contains(.control) { parts.append("ctrl") }
        if chord.modifiers.contains(.option) { parts.append("alt") }
        if chord.modifiers.contains(.shift) { parts.append("shift") }
        parts.append(name(chord.key))
        return parts.joined(separator: "-")
    }
}

extension Settings {
    @MainActor
    private func shortcutTable(
        _ keyForCharacter: @MainActor (String) -> Key?,
        _ modeNames: Set<String>,
        _ problems: inout [SettingsProblem],
    ) -> ShortcutTable {
        var table = ShortcutTable()
        addWorkspaceShortcuts(to: &table, keyForCharacter, &problems)
        for mode in modes {
            for (id, shortcut) in zip(mode.shortcuts.ids, mode.shortcuts) {
                let notation = KeyNames.standard.notation(shortcut.chord)
                let location = (place: SettingsPlace.shortcut(id), text: "Shortcuts › \(mode.name) › \(notation)")
                // A shortcut that was just added does nothing yet: it doesn't take its keys
                let commands = shortcut.isComplete ? compileActions(shortcut.actions, location, &problems, modeNames) : nil
                if commands != nil, let other = table.winner(shortcut.chord, inMode: mode.name) {
                    let message = switch other.source {
                        case .workspace: "It's also the shortcut of a workspace"
                        case .shortcut: "The shortcut is used twice"
                    }
                    problems.append(.init(location, message))
                }
                let binding = commands.map {
                    HotkeyBinding(
                        shortcut.chord.modifiers.eventFlags, shortcut.chord.key, $0,
                        descriptionWithKeyNotation: notation, keyRepeat: shortcut.keyRepeat,
                    )
                }
                table.add(.init(source: .shortcut(id), actions: Array(shortcut.actions), binding: binding), shortcut.chord, inMode: mode.name)
            }
        }
        return table
    }

    /// Go to / move the window to every workspace whose name is one key. Workspaces without such a key are left out
    @MainActor
    private func addWorkspaceShortcuts(
        to table: inout ShortcutTable,
        _ keyForCharacter: @MainActor (String) -> Key?,
        _ problems: inout [SettingsProblem],
    ) {
        let location = (place: SettingsPlace.workspaceShortcuts, text: "Shortcuts › \(mainModeId) › Workspaces")
        var goTo = workspaceShortcuts.goTo
        var moveWindowTo = workspaceShortcuts.moveWindowTo
        if goTo?.isEmpty == true || moveWindowTo?.isEmpty == true {
            problems.append(.init(location, "A modifier key is needed: a key alone would be taken from typing"))
            if goTo?.isEmpty == true { goTo = nil }
            if moveWindowTo?.isEmpty == true { moveWindowTo = nil }
        }
        if let goTo, goTo == moveWindowTo {
            problems.append(.init(location, "Going to a workspace and moving a window there need different modifier keys"))
            moveWindowTo = nil
        }
        let goToAction = workspaceShortcuts.goToTogglesBack ? Action.toggleWorkspace : Action.workspace
        for (modifiers, action) in [(goTo, goToAction), (moveWindowTo, Action.moveWindowToWorkspace)] {
            guard let modifiers else { continue }
            for name in workspaces.persistent where name.count == 1 {
                guard let key = keyForCharacter(name), case .cmd(let shell) = action(name).command else { continue }
                let chord = KeyChord(modifiers, key)
                let binding = HotkeyBinding(modifiers.eventFlags, key, shell, descriptionWithKeyNotation: KeyNames.standard.notation(chord))
                table.add(.init(source: .workspace(name), actions: [action(name)], binding: binding), chord, inMode: mainModeId)
            }
        }
    }
}

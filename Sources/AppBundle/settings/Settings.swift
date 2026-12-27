import AppKit
import Common
import HotKey

/// Everything the user can configure. It's edited in the window of MarSpace and stored by ``SettingsRepository``: the user never
/// edits a file. The runtime ``Config`` is compiled from it (``Settings/compile()``).
///
/// Typed throughout: actions, keys, layouts and directions are enums. Strings are only user data: workspace and mode
/// names, app bundle ids, title patterns, and custom command lines (the escape hatch for anything without a typed action)
@DecodableWithDefaults
struct Settings: Codable, Sendable, Equatable {
    /// 2: the shortcuts of the workspaces are generated (``workspaceShortcuts``)
    /// 3: window rules enter the fullscreen instead of toggling it
    static let currentSchemaVersion = 3

    var schemaVersion = Settings.currentSchemaVersion
    var general = General()
    var appearance = Appearance()
    var modes: [BindingMode] = [BindingMode(name: mainModeId)]
    var workspaceShortcuts = WorkspaceShortcuts()
    var windowRules: IdentifiedList<WindowRule> = []
    var workspaces = Workspaces()
    var automation = Automation()

    @DecodableWithDefaults
    struct General: Codable, Sendable, Equatable {
        var startAtLogin = false
        var focusFollowsMouse = false
        var newWindowPlacement: NewWindowPlacement = .dwindle
        var newDialogOnHiddenWorkspace: NewDialogOnHiddenWorkspace = .goToIt
        /// The layout of a workspace that `workspace-layout` didn't switch
        var defaultWorkspaceLayout: WorkspaceLayout = .tiling
        /// The root container of a tiling workspace: tiles or accordion
        var defaultRootLayout: Layout = .tiles
        /// The length of a column of a scrolling workspace, in percent of the screen
        var scrollingColumnWidth = 50
        static let scrollingColumnWidthLimits = SettingLimits(20 ... 100, .percent)
        /// Columns that fit on the screen of a scrolling workspace share it. Off: each keeps its width
        var columnsFillTheScreen = true
        var centersFocusedColumn = false
        /// The screen of a scrolling workspace slides along the columns
        var animateScrolling = true
        /// Two fingers sideways on the trackpad move through the columns of a scrolling workspace
        var trackpadScrollsColumns = true
        /// Held while the fingers move through the columns. nil: no modifier
        var trackpadScrollModifier: TrackpadScrollModifier? = nil
        /// The fingers going left bring the columns on the left: the other way around than macOS scrolls
        var reverseTrackpadScrollDirection = false
        var defaultRootOrientation: DefaultContainerOrientation = .auto
        var flattenContainers = true
        var oppositeOrientationForNestedContainers = true
        var accordionPadding = 30
        static let accordionPaddingLimits = SettingLimits(0 ... 100, .points)
        var automaticallyUnhideMacosHiddenApps = false
        /// How long the mouse rests while a window is dragged on the screen before the drag rearranges the layout instead of swapping,
        /// in milliseconds (see WindowDrag)
        var dragRearrangeDelay = 750
        /// Shorter can't be told from a quick drag
        static let dragRearrangeDelayLimits = SettingLimits(250 ... 2000, .milliseconds, step: 50)
        var updates: UpdatePolicy = .notify
        var agentAccess: AgentAccess = .off
    }

    /// See ``General/trackpadScrollModifier``
    enum TrackpadScrollModifier: String, Codable, Sendable, CaseIterable {
        case option, command, control, shift

        var modifier: KeyChord.Modifiers {
            switch self {
                case .option: .option
                case .command: .command
                case .control: .control
                case .shift: .shift
            }
        }
    }

    @DecodableWithDefaults
    struct Appearance: Codable, Sendable, Equatable {
        var gaps = Gaps()
        var focusBorder = FocusBorder()

        @DecodableWithDefaults
        struct Gaps: Codable, Sendable, Equatable {
            /// Of each of the six
            static let limits = SettingLimits(0 ... 60, .points)
            var innerHorizontal = 0
            var innerVertical = 0
            var outerLeft = 0
            var outerRight = 0
            var outerTop = 0
            var outerBottom = 0
            /// A workspace with one tiling window: the window fills the screen, without the gaps at the screen edges
            var noneAroundSingleWindow = false
        }

        @DecodableWithDefaults
        struct FocusBorder: Codable, Sendable, Equatable {
            var isEnabled = false
            var color: BorderColor = .solid(ARGB(0xFF33_CCFF))
            var width = 4
            static let widthLimits = SettingLimits(1 ... 20, .points)
            var radius = 12
            static let radiusLimits = SettingLimits(0 ... 50, .points)
        }
    }

    /// Shortcuts for every workspace whose name is one key (1 … 9, A … Z): these modifiers and the key that types the name on
    /// the keyboard layout of macOS. nil: no such shortcuts
    @DecodableWithDefaults
    struct WorkspaceShortcuts: Codable, Sendable, Equatable {
        var goTo: KeyChord.Modifiers? = [.control, .option]
        /// The shortcut of the workspace that is shown goes back to the previous workspace (Hyprland's
        /// `workspace_back_and_forth`)
        var goToTogglesBack = false
        var moveWindowTo: KeyChord.Modifiers? = [.control, .option, .shift]
    }

    @DecodableWithDefaults
    struct BindingMode: Codable, Sendable, Equatable, Identifiable {
        var name: String
        var shortcuts: IdentifiedList<Shortcut> = []

        var id: String { name }
    }

    @DecodableWithDefaults
    struct Shortcut: Codable, Sendable, Equatable {
        var chord: KeyChord
        var actions: IdentifiedList<Action> = []
        /// The actions run again and again while the keys are held, like a key that types. nil: by what the shortcut does
        /// (``keyRepeat``)
        var repeatsWhileHeld: Bool? = nil
    }

    /// The window rule runs its actions when a matching window appears (on-window-detected)
    @DecodableWithDefaults
    struct WindowRule: Codable, Sendable, Equatable {
        var condition = Settings.WindowCondition()
        var actions: IdentifiedList<Action> = []
        var checkFurtherRules = false
    }

    /// All the set fields must match
    @DecodableWithDefaults
    struct WindowCondition: Codable, Sendable, Equatable {
        var appBundleId: String? = nil
        /// Case-insensitive regular expression, matches a substring
        var appNamePattern: String? = nil
        /// Case-insensitive regular expression, matches a substring
        var windowTitlePattern: String? = nil
        var workspace: String? = nil
        var duringStartup: Bool? = nil
    }

    @DecodableWithDefaults
    struct Workspaces: Codable, Sendable, Equatable {
        /// Kept even when they are empty, in this order
        var persistent: [String] = []
        var monitorAssignments: IdentifiedList<MonitorAssignment> = []

        /// Where one has to be named, until the user names it. MarSpace gives a monitor without a workspace one with a number too
        var suggested: String { persistent.first ?? "1" }
    }

    /// The workspace is shown on the first of the monitors that is connected
    @DecodableWithDefaults
    struct MonitorAssignment: Codable, Sendable, Equatable {
        var workspace: String
        var monitors: [MonitorSelector] = []

        /// The others stay: they count while this one isn't connected. An index that is gone changes nothing, a menu may still be open
        mutating func replaceMonitor(at index: Int, with monitor: MonitorSelector) {
            if monitors.indices.contains(index) { monitors[index] = monitor }
        }

        mutating func removeMonitor(at index: Int) {
            if monitors.indices.contains(index) { monitors.remove(at: index) }
        }
    }

    @DecodableWithDefaults
    struct Automation: Codable, Sendable, Equatable {
        var afterStartup: IdentifiedList<Action> = []
        var onFocusChanged: IdentifiedList<Action> = []
        var onFocusedMonitorChanged: IdentifiedList<Action> = []
        var onModeChanged: IdentifiedList<Action> = []
    }
}

/// 0xAARRGGBB
struct ARGB: Codable, Sendable, Equatable, Hashable {
    var value: UInt32

    init(_ value: UInt32) { self.value = value }
}

enum BorderColor: Codable, Sendable, Equatable {
    case solid(ARGB)
    case gradient(start: ARGB, end: ARGB, direction: GradientDirection)

    /// Hyprland's colors
    static let blueToGreen = Self.gradient(start: ARGB(0xEE33_CCFF), end: green, direction: .topLeftToBottomRight)
    static let green = ARGB(0xEE00_FF99)

    enum GradientDirection: String, Codable, Sendable, CaseIterable {
        case topLeftToBottomRight
        case topRightToBottomLeft
    }
}

enum MonitorSelector: Codable, Sendable, Equatable {
    case main
    case secondary
    /// 1-based, monitors sorted from left to right
    case number(Int)
    /// Case-insensitive regular expression for the monitor name
    case nameMatching(String)

    /// The numbers that can be chosen, whichever monitors are connected now: the settings may be for another desk. One digit, further
    /// ones have a name
    static let numbers = 1 ... 9
}

/// A key and its modifiers. The key is stored by its virtual key code (the physical key), shown by the name of the
/// keyboard layout preset
struct KeyChord: Codable, Sendable, Equatable, Hashable {
    var modifiers: Modifiers
    var key: Key

    struct Modifiers: OptionSet, Codable, Sendable, Hashable {
        let rawValue: UInt8

        static let control = Modifiers(rawValue: 1 << 0)
        static let option = Modifiers(rawValue: 1 << 1)
        static let shift = Modifiers(rawValue: 1 << 2)
        static let command = Modifiers(rawValue: 1 << 3)
    }

    init(_ modifiers: Modifiers, _ key: Key) {
        self.modifiers = modifiers
        self.key = key
    }

    private enum CodingKeys: String, CodingKey { case modifiers, keyCode }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modifiers = try container.decode(Modifiers.self, forKey: .modifiers)
        let keyCode = try container.decode(UInt32.self, forKey: .keyCode)
        guard let key = Key(carbonKeyCode: keyCode) else {
            throw DecodingError.dataCorruptedError(forKey: .keyCode, in: container, debugDescription: "Unknown key code \(keyCode)")
        }
        self.key = key
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modifiers, forKey: .modifiers)
        try container.encode(key.carbonKeyCode, forKey: .keyCode)
    }
}

extension NewWindowPlacement: Codable {}
extension NewDialogOnHiddenWorkspace: Codable {}
extension Layout: Codable {}
extension WorkspaceLayout: Codable {}
extension DefaultContainerOrientation: Codable {}

extension Settings.Shortcut {
    /// Just added, without an action yet: it's shown, and the engine skips it (it doesn't take its keys)
    var isComplete: Bool { !actions.isEmpty }

    /// Unless it's set: a shortcut that only goes a step repeats, one step isn't the size or the place that one wants
    var keyRepeat: KeyRepeat {
        repeatsWhileHeld.map { $0 ? .always : .never } ?? keyRepeatOfTheActions
    }

    private var keyRepeatOfTheActions: KeyRepeat {
        let ofActions = Set(actions.map(\.keyRepeat))
        return ofActions.count == 1 ? ofActions.first ?? .never : .never
    }

    /// The switch of the shortcut. What it does by itself anyway isn't set: so a switch that is turned on and off again leaves nothing behind
    var isAlwaysRepeated: Bool {
        get { keyRepeat == .always }
        set { repeatsWhileHeld = newValue == (keyRepeatOfTheActions == .always) ? nil : newValue }
    }
}

extension Settings {
    /// The user moved a window of the app to a workspace with a shortcut: the window rule of the app moves its windows
    /// there, like a rule made in the window of MarSpace. Its existing rule (the one for the app alone) gets the workspace
    /// - Parameter newRuleId: of the rule, if the app has none yet
    /// - Returns: the id of its rule
    @discardableResult
    mutating func assign(_ bundleId: String, toWorkspace workspace: String, newRuleId: IdentifiedList<WindowRule>.ID = .init()) -> IdentifiedList<WindowRule>.ID {
        let move = Action.moveWindowToWorkspace(workspace)
        guard let rule = windowRules.firstIndex(where: { $0.condition == WindowCondition(appBundleId: bundleId) }) else {
            windowRules.append(WindowRule(condition: WindowCondition(appBundleId: bundleId), actions: [move]), id: newRuleId)
            return newRuleId
        }
        if let action = windowRules[rule].actions.firstIndex(where: { if case .moveWindowToWorkspace = $0 { true } else { false } }) {
            windowRules[rule].actions[action] = move
        } else {
            windowRules[rule].actions.insert(move, at: 0)
        }
        return windowRules.ids[rule]
    }
}

extension Settings.WindowRule {
    /// Just added, without an action yet: it's shown, and the engine skips it (it doesn't stop the next rules either)
    var isComplete: Bool { !actions.isEmpty }
}

extension [Settings.BindingMode] {
    /// The shortcut with the id, whichever mode it is in. nil: none has it (anymore). Setting nil removes it
    subscript(shortcut id: IdentifiedList<Settings.Shortcut>.ID) -> Settings.Shortcut? {
        get { lazy.compactMap { $0.shortcuts[id: id] }.first }
        set {
            for index in indices { self[index].shortcuts[id: id] = newValue } // Those without the id stay as they are
        }
    }
}

extension Settings {
    /// A new mode has the way out of it already: Esc, back to the main mode
    /// - Returns: false if the name is empty or taken
    mutating func addMode(_ name: String) -> Bool {
        guard !name.isEmpty, !modes.contains(where: { $0.name == name }) else { return false }
        modes.append(BindingMode(name: name, shortcuts: [Shortcut(chord: KeyChord([], .escape), actions: [.enterMode(mainModeId)])]))
        return true
    }
}

extension KeyChord {
    private static let functionKeys: Set<Key> = [
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12, .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20,
    ]

    /// They are typed with fn, or have its flag without it
    static let keysOfFn = functionKeys.union([.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown, .forwardDelete, .help])

    /// Apps type or move the cursor with it. A shortcut of the main mode, which is there all the time, takes it from all of them
    var isUsedByApps: Bool { modifiers.isSubset(of: .shift) && !Self.functionKeys.contains(key) }
}

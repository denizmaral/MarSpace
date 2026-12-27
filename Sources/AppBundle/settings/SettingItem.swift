import Common

/// Every setting that the user has, once: its name, what kind of control it gets, and where it is. The places draw their rows from it.
/// A field of ``Settings`` without an item fails `SettingItemTest`
@MainActor
enum SettingItem: CaseIterable {
    case gapsBetweenWindows, gapsAtTheEdges, noGapsAroundSingleWindow
    case border, borderColor, borderWidth, borderCorners
    case newWindowPlacement
    case focusFollowsMouse, dialogs
    case holdToRearrange
    case workspaceLayout, orientation, accordionPadding, mergeContainers, alternateOrientation, persistentWorkspaces
    case columnWidth, columnsFillTheScreen, centersFocusedColumn, animateScrolling, trackpad, trackpadModifier, trackpadDirection
    case monitorAssignments
    case startAtLogin, unhideApps, updates
    case agents
    case shortcuts, workspaceShortcuts
    case windowRules, automation

    var title: String {
        switch self {
            case .gapsBetweenWindows: "Between windows"
            case .gapsAtTheEdges: "At the screen edges"
            case .noGapsAroundSingleWindow: "None around a single window"
            case .border: "Border"
            case .borderColor: "Color"
            case .borderWidth: "Width"
            case .borderCorners: "Corners"
            case .newWindowPlacement: "Where a new window goes"
            case .focusFollowsMouse: "Focus follows the mouse"
            case .dialogs: "Dialogs on other workspaces"
            case .holdToRearrange: "Hold to rearrange"
            case .workspaceLayout: "Layout"
            case .orientation: "Direction of the tiles"
            case .accordionPadding: "Accordion padding"
            case .mergeContainers: "Merge containers with a single window"
            case .alternateOrientation: "Alternate the direction of nested containers"
            case .persistentWorkspaces: "Always there"
            case .columnWidth: "Width of a column"
            case .columnsFillTheScreen: "Columns fill the screen"
            case .centersFocusedColumn: "Focused column in the middle"
            case .animateScrolling: "Slide the columns"
            case .trackpad: "Two fingers move through the columns"
            case .trackpadModifier: "While holding"
            case .trackpadDirection: "Reverse the direction"
            case .monitorAssignments: "Workspaces that stay on a monitor"
            case .startAtLogin: "Open at login"
            case .unhideApps: "Unhide hidden apps"
            case .updates: "New versions"
            case .agents: "What agents can do"
            case .shortcuts: "Shortcuts"
            case .workspaceShortcuts: "Shortcuts of the workspaces"
            case .windowRules: "When a window opens"
            case .automation: "When something changes"
        }
    }

    /// What the title doesn't say. nil: it says all
    var note: String? {
        switch self {
            case .focusFollowsMouse: "Not on a floating workspace, where windows cover each other"
            case .dialogs: "An app opens one while its workspace isn't shown"
            case .holdToRearrange: "A quick drag by the title bar swaps two windows. After holding still, the window goes beside another one"
            case .workspaceLayout: "Of a workspace, until you give it another one"
            case .orientation: "Automatic: beside each other on a wide monitor, above each other on a tall one"
            case .accordionPadding: "How much is seen of the windows behind"
            case .persistentWorkspaces: "In this order, also while they are empty. Others come and go with their windows"
            case .columnsFillTheScreen: "If they all fit on it. Otherwise each keeps its width, and the rest stays empty"
            case .centersFocusedColumn: "At the ends only if the columns don't have to fill the screen"
            case .trackpad: "Sideways on the trackpad. Up and down stays with the apps"
            case .trackpadModifier: "Without the key, the apps get the two fingers"
            case .unhideApps: "Apps hidden with ⌘H come back right away"
            case .updates: "Asks GitHub, without a word about you or your Mac. Nothing is installed without a click"
            case .agents: "Such as Claude. They see your windows with their titles, which are often names of documents, web pages and mails"
            default: nil
        }
    }

    var control: SettingControl {
        typealias General = Settings.General
        typealias Border = Settings.Appearance.FocusBorder
        return switch self {
            case .gapsBetweenWindows:
                .sides([("Beside each other", \.appearance.gaps.innerHorizontal), ("Above each other", \.appearance.gaps.innerVertical)], Settings.Appearance.Gaps.limits)
            case .gapsAtTheEdges:
                .sides([
                    ("Top", \.appearance.gaps.outerTop), ("Bottom", \.appearance.gaps.outerBottom),
                    ("Left", \.appearance.gaps.outerLeft), ("Right", \.appearance.gaps.outerRight),
                ], Settings.Appearance.Gaps.limits)
            case .noGapsAroundSingleWindow: .toggle(\.appearance.gaps.noneAroundSingleWindow)
            case .border: .toggle(\.appearance.focusBorder.isEnabled)
            case .borderColor: .color(\.appearance.focusBorder.color)
            case .borderWidth: .number(\.appearance.focusBorder.width, Border.widthLimits)
            case .borderCorners: .number(\.appearance.focusBorder.radius, Border.radiusLimits)
            case .newWindowPlacement: .placement(\.general.newWindowPlacement)
            case .focusFollowsMouse: .toggle(\.general.focusFollowsMouse)
            case .dialogs: .choice(SettingChoice(\.general.newDialogOnHiddenWorkspace, NewDialogOnHiddenWorkspace.allCases.map { ($0, $0.title) }))
            case .holdToRearrange: .number(\.general.dragRearrangeDelay, General.dragRearrangeDelayLimits)
            case .workspaceLayout: .choice(SettingChoice(\.general.defaultLayout, General.DefaultLayout.allCases.map { ($0, $0.title) }))
            case .orientation: .choice(SettingChoice(\.general.defaultRootOrientation, DefaultContainerOrientation.allCases.map { ($0, $0.title) }))
            case .accordionPadding: .number(\.general.accordionPadding, General.accordionPaddingLimits)
            case .mergeContainers: .toggle(\.general.flattenContainers)
            case .alternateOrientation: .toggle(\.general.oppositeOrientationForNestedContainers)
            case .persistentWorkspaces: .persistentWorkspaces
            case .columnWidth: .number(\.general.scrollingColumnWidth, General.scrollingColumnWidthLimits)
            case .columnsFillTheScreen: .toggle(\.general.columnsFillTheScreen)
            case .centersFocusedColumn: .toggle(\.general.centersFocusedColumn)
            case .animateScrolling: .toggle(\.general.animateScrolling)
            case .trackpad: .toggle(\.general.trackpadScrollsColumns)
            case .trackpadModifier:
                .choice(SettingChoice(\.general.trackpadScrollModifier, [(nil, "No key")] + Settings.TrackpadScrollModifier.allCases.map { ($0, $0.modifier.title) }))
            case .trackpadDirection: .toggle(\.general.reverseTrackpadScrollDirection)
            case .monitorAssignments: .monitorAssignments
            case .startAtLogin: .toggle(\.general.startAtLogin)
            case .unhideApps: .toggle(\.general.automaticallyUnhideMacosHiddenApps)
            case .updates: .updates(SettingChoice(\.general.updates, UpdatePolicy.allCases.map { ($0, $0.title) }))
            case .agents: .agents(SettingChoice(\.general.agentAccess, AgentAccess.allCases.map { ($0, $0.title) }))
            case .shortcuts, .workspaceShortcuts, .windowRules, .automation: .itsPlace
        }
    }

    var section: SettingSection {
        switch self {
            case .gapsBetweenWindows, .gapsAtTheEdges, .noGapsAroundSingleWindow: .gaps
            case .border, .borderColor, .borderWidth, .borderCorners: .focusedWindow
            case .newWindowPlacement: .newWindows
            case .focusFollowsMouse, .dialogs: .focus
            case .holdToRearrange: .dragging
            case .workspaceLayout, .orientation, .accordionPadding, .mergeContainers, .alternateOrientation, .persistentWorkspaces: .workspaces
            case .columnWidth, .columnsFillTheScreen, .centersFocusedColumn, .animateScrolling, .trackpad, .trackpadModifier, .trackpadDirection: .scrolling
            case .monitorAssignments: .monitors
            case .startAtLogin, .unhideApps, .updates: .marSpace
            case .agents: .agents
            case .shortcuts, .workspaceShortcuts: .shortcuts
            case .windowRules, .automation: .rules
        }
    }

    /// The setting that has to be on for it to mean something
    private var needs: Self? {
        switch self {
            case .borderColor, .borderWidth, .borderCorners: .border
            case .trackpadModifier, .trackpadDirection: .trackpad
            default: nil
        }
    }

    func isShown(in settings: Settings) -> Bool {
        guard case .toggle(let isOn)? = needs?.control else { return true }
        return settings[keyPath: isOn]
    }
}

/// Settings that stand together under a heading
@MainActor
enum SettingSection: CaseIterable {
    case gaps, focusedWindow
    case newWindows, focus, dragging, workspaces, scrolling, monitors, agents, marSpace
    case shortcuts
    case rules

    var title: String {
        switch self {
            case .gaps: "Gaps"
            case .focusedWindow: "Focused window"
            case .newWindows: "Where a new window goes"
            case .focus: "Focus"
            case .dragging: "Dragging a window"
            case .workspaces: "Workspaces"
            case .scrolling: "Scrolling workspaces"
            case .monitors: "Monitors"
            case .agents: "AI agents"
            case .marSpace: aeroSpaceAppName
            case .shortcuts: "Shortcuts"
            case .rules: "Rules"
        }
    }

    var place: WindowPlace {
        switch self {
            case .gaps, .focusedWindow: .look
            case .newWindows, .focus, .dragging, .workspaces, .scrolling, .monitors, .agents, .marSpace: .behavior
            case .shortcuts: .shortcuts
            case .rules: .rules
        }
    }

    var items: [SettingItem] { SettingItem.allCases.filter { $0.section == self } }
}

/// The control of a setting. ``SettingRow`` is made from it and from nothing else: it can't show another setting than its own
enum SettingControl {
    case toggle(WritableKeyPath<Settings, Bool>)
    case number(WritableKeyPath<Settings, Int>, SettingLimits)
    /// One slider while they are equal
    case sides([(title: String, value: WritableKeyPath<Settings, Int>)], SettingLimits)
    case choice(SettingChoice)
    /// With what is known about the next version
    case updates(SettingChoice)
    /// With what an agent needs to connect
    case agents(SettingChoice)
    case placement(WritableKeyPath<Settings, NewWindowPlacement>)
    case color(WritableKeyPath<Settings, BorderColor>)
    case persistentWorkspaces
    case monitorAssignments
    /// A whole place is its control
    case itsPlace
}

/// One of several values, of whatever type
struct SettingChoice {
    let titles: [String]
    /// The index of its title. nil: a value that isn't offered
    let chosen: (Settings) -> Int?
    let choose: (Int, inout Settings) -> Void

    init<Value: Equatable>(_ value: WritableKeyPath<Settings, Value>, _ options: [(value: Value, title: String)]) {
        titles = options.map(\.title)
        chosen = { settings in options.firstIndex { $0.value == settings[keyPath: value] } }
        choose = { index, settings in if let option = options.getOrNil(atIndex: index) { settings[keyPath: value] = option.value } }
    }
}

extension Settings.General {
    /// The layout of a workspace that `workspace-layout` didn't switch, with the root container of a tiling one: one choice for the user
    enum DefaultLayout: CaseIterable {
        case tiles, accordion, scrolling, floating

        var title: String {
            switch self {
                case .tiles: "Tiles"
                case .accordion: "Accordion"
                case .scrolling: "Scrolling"
                case .floating: "Floating"
            }
        }
    }

    var defaultLayout: DefaultLayout {
        get {
            switch defaultWorkspaceLayout {
                case .tiling: defaultRootLayout == .accordion ? .accordion : .tiles
                case .scrolling: .scrolling
                case .floating: .floating
            }
        }
        set {
            switch newValue {
                case .tiles: (defaultWorkspaceLayout, defaultRootLayout) = (.tiling, .tiles)
                case .accordion: (defaultWorkspaceLayout, defaultRootLayout) = (.tiling, .accordion)
                case .scrolling: defaultWorkspaceLayout = .scrolling
                case .floating: defaultWorkspaceLayout = .floating
            }
        }
    }
}

extension NewWindowPlacement: CaseIterable {
    static let allCases: [NewWindowPlacement] = [.dwindle, .balanced, .i3]

    var title: String {
        switch self {
            case .dwindle: "Split the focused window"
            case .balanced: "Split the largest window"
            case .i3: "Beside the focused window"
        }
    }
}

extension NewDialogOnHiddenWorkspace {
    var title: String {
        switch self {
            case .goToIt: "Go to them"
            case .waits: "Let them wait"
        }
    }
}

extension DefaultContainerOrientation: CaseIterable {
    static let allCases: [DefaultContainerOrientation] = [.auto, .horizontal, .vertical]

    var title: String {
        switch self {
            case .auto: "Automatic"
            case .horizontal: "Beside each other"
            case .vertical: "Above each other"
        }
    }
}

extension AgentAccess {
    var title: String {
        switch self {
            case .off: "Nothing"
            case .look: "Look"
        }
    }
}

extension BorderColor {
    static let presets: [(title: String, color: BorderColor)] = [
        ("Blue to green", .blueToGreen),
        ("Orange to pink", .gradient(start: ARGB(0xEEFF_6B33), end: ARGB(0xEEFF_3380), direction: .topLeftToBottomRight)),
        ("Gray", .solid(ARGB(0xFF99_9999))),
    ]
}

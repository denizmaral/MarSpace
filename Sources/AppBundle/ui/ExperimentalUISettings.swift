import SwiftUI

/// The look of the menu bar item, kept in the user defaults. Read once: the menu bar item is drawn from them after every
/// refresh session that changes what it shows
struct ExperimentalUISettings {
    /// Where they come from, and go to when they are changed
    private let defaults: UserDefaults
    var displayStyle: MenuBarStyle {
        didSet { defaults.setValue(displayStyle.rawValue, forKey: ExperimentalUISettingsItems.displayStyle.rawValue) }
    }
    /// The workspaces that the strips of the menu bar item show (pills, dots, …), also when they are empty. None: all
    /// workspaces with windows. See ``MenuBarState/strip``
    var favoriteWorkspaces: [String] {
        didSet { defaults.setValue(favoriteWorkspaces, forKey: ExperimentalUISettingsItems.favoriteWorkspaces.rawValue) }
    }

    /// The strips of the menu bar item group the workspaces by monitor; the pills draw a bay around each group (with
    /// more than one monitor)
    var groupsWorkspacesByMonitor: Bool {
        didSet { defaults.setValue(groupsWorkspacesByMonitor, forKey: ExperimentalUISettingsItems.groupsWorkspacesByMonitor.rawValue) }
    }

    /// A click on a workspace in the row of the menu bar item focuses it (see ``MenuBarClicks``). Off: every click opens
    /// the panel
    var switchesWorkspaceOnClick: Bool {
        didSet { defaults.setValue(switchesWorkspaceOnClick, forKey: ExperimentalUISettingsItems.switchesWorkspaceOnClick.rawValue) }
    }

    init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        displayStyle = MenuBarStyle(saved: defaults.string(forKey: ExperimentalUISettingsItems.displayStyle.rawValue))
        favoriteWorkspaces = defaults.stringArray(forKey: ExperimentalUISettingsItems.favoriteWorkspaces.rawValue) ?? []
        switchesWorkspaceOnClick = defaults.object(forKey: ExperimentalUISettingsItems.switchesWorkspaceOnClick.rawValue) as? Bool ?? true
        groupsWorkspacesByMonitor = defaults.bool(forKey: ExperimentalUISettingsItems.groupsWorkspacesByMonitor.rawValue)
    }
}

/// The style of the menu bar item. Saved by its raw value, read with ``init(saved:)``. The panel shows them in this order
enum MenuBarStyle: String, CaseIterable, Identifiable, Equatable, Hashable {
    case workspaceApps
    case deck
    case map
    case systemText
    case pills
    case dots
    case dial
    case shelf
    case panes
    case skyline

    /// A style that MarSpace had once becomes the one that says the same. nil (nothing was chosen) or a style of a newer MarSpace:
    /// the text
    init(saved: String?) {
        self = switch saved {
            case "squares": .workspaceApps
            case "matrix", "heft": .skyline
            case "i3", "i3Ordered": .pills
            case let saved?: Self(rawValue: saved) ?? .systemText // Also "monospacedText"
            case nil: .systemText
        }
    }

    var id: String { rawValue }
    var title: String {
        switch self {
            case .workspaceApps: "Workspace and apps"
            case .deck: "Deck"
            case .map: "Map"
            case .systemText: "System font"
            case .pills: "Pills"
            case .dots: "Dots"
            case .dial: "Dial"
            case .shelf: "Shelf"
            case .panes: "Panes"
            case .skyline: "Skyline"
        }
    }

    /// How the style shows the number of windows of a workspace: a window that comes or goes is animated only if it
    /// changes the bucket. nil: the style doesn't show it
    func windowCountBucket(_ count: Int) -> Int? {
        switch self {
            case .panes, .skyline: min(count, 4)
            case .workspaceApps, .deck, .map, .systemText, .pills, .dots, .dial, .shelf: nil
        }
    }

    enum WindowFact {
        /// ``WorkspacePicture/frontToBack``
        case order
        /// ``WorkspacePicture/places``
        case places
    }

    /// What the style shows of the windows of the focused workspace, beyond their number and their apps
    var facts: Set<WindowFact> {
        switch self {
            case .map: [.order, .places]
            case .deck: [.order]
            case .workspaceApps, .systemText, .pills, .dots, .dial, .shelf, .panes, .skyline: []
        }
    }

    /// Shows a row of workspaces: the favorites choose them, and a click on one focuses it
    var showsStrip: Bool {
        switch self {
            case .pills, .dots, .dial, .shelf, .panes, .skyline: true
            case .workspaceApps, .deck, .map, .systemText: false
        }
    }

    var explanation: String {
        switch self {
            case .workspaceApps: "The focused workspace and its apps"
            case .deck: "The focused workspace and its apps as a deck of cards, the one in front on top"
            case .map: "The focused workspace and where its windows are on the screen, the one in front lit"
            case .systemText: "The workspace that each monitor shows, as text"
            case .pills: "The workspaces with windows, the focused one filled, one shown on another monitor outlined"
            case .dots: "A dot for each workspace with windows, the focused one with its name"
            case .dial: "The focused workspace between its neighbors, always equally wide if each name is a letter from A to Z or a digit"
            case .shelf: "Each workspace as the icon of its app, the focused one with its apps"
            case .panes: "Each workspace as a small screen, split into its windows"
            case .skyline: "A bar for each workspace, as high as it has windows"
        }
    }
}

enum ExperimentalUISettingsItems: String {
    case displayStyle
    case favoriteWorkspaces
    case switchesWorkspaceOnClick
    case groupsWorkspacesByMonitor
}

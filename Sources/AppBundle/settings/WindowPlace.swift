/// Where the settings are, for the user: what the bar of the window leads to. The search names them too
enum WindowPlace: String, CaseIterable, Identifiable {
    case workspaces, shortcuts, rules, look, behavior

    var id: Self { self }

    var title: String {
        switch self {
            case .workspaces: "Workspaces"
            case .shortcuts: "Shortcuts"
            case .rules: "Rules"
            case .look: "Look"
            case .behavior: "Behavior"
        }
    }

    var symbol: String {
        switch self {
            case .workspaces: "square.grid.2x2"
            case .shortcuts: "keyboard"
            case .rules: "macwindow"
            case .look: "paintbrush"
            case .behavior: "slider.horizontal.3"
        }
    }
}

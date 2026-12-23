import AppKit
import Common

public final class TrayMenuModel: ObservableObject {
    @MainActor public static let shared = TrayMenuModel()

    private init() {}

    @Published var experimentalUISettings: ExperimentalUISettings = ExperimentalUISettings()
    @Published var settingsHaveProblems: Bool = false
    /// See ``previewMenuBarStyle(_:)``. Never saved
    @Published private(set) var previewStyle: MenuBarStyle? = nil

    /// What the menu bar item shows. A change of it is animated by the item (see ``MenuBarAnimator/follow(_:)``)
    @MainActor var menuBarState: MenuBarState {
        menuBarState(in: previewStyle ?? experimentalUISettings.displayStyle, settingsHaveProblems: settingsHaveProblems)
    }

    /// The item in a style, for the panel: without the warning about the settings, which every style shows
    @MainActor func menuBarStateForPreview(in style: MenuBarStyle) -> MenuBarState { menuBarState(in: style, settingsHaveProblems: false) }

    @MainActor private func menuBarState(in style: MenuBarStyle, settingsHaveProblems: Bool) -> MenuBarState {
        MenuBarState(
            style: style,
            desk: Desk.shared.picture,
            settingsHaveProblems: settingsHaveProblems,
            favorites: experimentalUISettings.favoriteWorkspaces,
            groupsByMonitor: experimentalUISettings.groupsWorkspacesByMonitor,
        )
    }

    /// The menu bar item shows the style for a moment (the mouse is over it in the panel), without saving it. nil: the
    /// chosen style again
    @MainActor func previewMenuBarStyle(_ style: MenuBarStyle?) {
        if style != previewStyle { previewStyle = style }
    }

    /// The workspace is shown in the strips of the menu bar item, or not any more: it comes in or shrinks away. A new
    /// favorite goes before the first one that comes after it in the order of the workspaces
    @MainActor func toggleFavorite(_ workspace: String) {
        var favorites = experimentalUISettings.favoriteWorkspaces
        if let index = favorites.firstIndex(of: workspace) {
            favorites.remove(at: index)
        } else {
            let key = workspace.toLogicalSegments()
            favorites.insert(workspace, at: favorites.firstIndex { key < $0.toLogicalSegments() } ?? favorites.endIndex)
        }
        setFavorites(favorites)
    }

    /// A workspace is dragged into the strip in the panel, or within it, before `other` (nil: at the end). Without
    /// favorites, the workspaces that the strip shows become the favorites, the dragged one joins them (see ``StripWell``)
    @MainActor func dropFavorite(_ workspace: String, before other: String?) {
        setFavorites(StripWell.favorites(dropping: workspace, before: other, in: favoritesOrStrip))
    }

    /// A workspace is dragged out of the strip in the panel
    @MainActor func removeFavorite(_ workspace: String) {
        setFavorites(StripWell.favorites(removing: workspace, from: favoritesOrStrip))
    }

    @MainActor private var favoritesOrStrip: [String] {
        let favorites = experimentalUISettings.favoriteWorkspaces
        return favorites.isEmpty ? menuBarState.strip.map(\.name) : favorites
    }

    @MainActor private func setFavorites(_ favorites: [String]) {
        if favorites != experimentalUISettings.favoriteWorkspaces { experimentalUISettings.favoriteWorkspaces = favorites }
    }

    /// All workspaces with windows are shown in the strips of the menu bar item again
    @MainActor func clearFavorites() {
        setFavorites([])
    }
}

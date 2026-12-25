@testable import AppBundle
import AppKit
import Common
import OrderedCollections
import Testing

/// Which exits of the panel were taken. None of them leads anywhere: a test shows no window, and doesn't quit
@MainActor
final class ExitsForTest {
    enum Exit: Equatable { case close, window(showsHealth: Bool), search, quit }

    private(set) var list: [Exit] = []
    /// What `MenuBarItem` does with its panel
    var whenClosed: @MainActor (BorrowedKeyboard.Closing) -> Void = { _ in }

    /// They hold this object
    var exits: PanelModel.Exits {
        PanelModel.Exits(
            close: { _, closing in
                if self.list.contains(.close) { return } // It's gone
                self.list.append(.close)
                self.whenClosed(closing)
            },
            openWindow: { self.list.append(.window(showsHealth: $0)) },
            search: { self.list.append(.search) }, quit: { self.list.append(.quit) },
        )
    }
}

/// As many as the owner has: nine workspaces with windows, T focused, the other ones empty (and persistent)
/// - Parameter style: the chosen style. "Workspace and apps" shows no row of workspaces, so there is nothing to customize
@MainActor
func withPanelDesk<T>(style: MenuBarStyle = .workspaceApps, favorites: [String] = [], _ body: () async throws -> T) async rethrows -> T {
    let undo = setUpPanelDesk(style: style, favorites: favorites)
    defer { undo() }
    return try await body()
}

/// See the other one
@MainActor
func withPanelDesk<T>(style: MenuBarStyle = .workspaceApps, favorites: [String] = [], _ body: () throws -> T) rethrows -> T {
    let undo = setUpPanelDesk(style: style, favorites: favorites)
    defer { undo() }
    return try body()
}

/// - Returns: puts back what isn't of the desk
@MainActor
private func setUpPanelDesk(style: MenuBarStyle, favorites: [String]) -> @MainActor () -> Void {
    let (model, engine) = (TrayMenuModel.shared, EngineState.shared)
    let before = (model.experimentalUISettings, engine.mayControlWindows)
    // Defaults of its own: nothing is written into those of the process
    let suite = "PanelTest"
    let defaults = UserDefaults(suiteName: suite).orDie()
    defaults.removePersistentDomain(forName: suite)
    defaults.set(style.rawValue, forKey: ExperimentalUISettingsItems.displayStyle.rawValue)
    defaults.set(favorites, forKey: ExperimentalUISettingsItems.favoriteWorkspaces.rawValue)
    model.experimentalUISettings = ExperimentalUISettings(defaults)
    engine.mayControlWindows = true // Otherwise the panel has the steps to the permission, and nothing else

    setUpWorkspacesForTests()
    config.persistentWorkspaces = OrderedSet("123456789ABCDEFGIMNOPQRSTUVWXYZ".map(String.init))
    var id: UInt64 = 0
    for (name, count) in [("1", 2), ("C", 1), ("F", 4), ("G", 1), ("I", 1), ("M", 1), ("P", 1), ("T", 4), ("X", 1)] {
        for _ in 0 ..< count {
            id += 1
            TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: name).rootTilingContainer)
        }
    }
    #expect(Workspace.get(byName: "T").focusWorkspace())
    Workspace.garbageCollectUnusedWorkspaces()
    Desk.shared.takePicture()
    return {
        (model.experimentalUISettings, engine.mayControlWindows) = before
        model.previewMenuBarStyle(nil)
        defaults.removePersistentDomain(forName: suite)
    }
}

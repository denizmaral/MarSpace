import Common
import CoreGraphics

/// A picture of the desk as it's drawn: what is under the mouse, and where a window is
struct DeskSurface {
    let picture: DeskPicture
    let plan: MapPlan

    /// What the mouse can carry
    enum Thing: Equatable {
        case window(WindowPicture)
        case workspace(WorkspacePicture)
    }

    struct Found {
        let thing: Thing
        /// The workspace that it is, or that it's on
        let workspace: String
        let frame: CGRect
    }

    /// The window in front at the point. Where none is, on the ground of a workspace or on its name, the workspace, if there is another monitor
    /// that it can go to
    func thing(at point: CGPoint) -> Found? {
        if let window = window(at: point) { return window }
        guard plan.heights.count > 1, let workspace = picture.workspaces.first(where: { plan.card(of: $0.name)?.contains(point) == true }),
              let screen = plan.screens[workspace.name]
        else { return nil }
        return Found(thing: .workspace(workspace), workspace: workspace.name, frame: screen)
    }

    /// The window in front at the point
    private func window(at point: CGPoint) -> Found? {
        for workspace in picture.workspaces {
            guard let screen = plan.screens[workspace.name], screen.contains(point) else { continue }
            let tile = workspace.tiles(in: screen.size).last { $0.rect.offsetBy(dx: screen.minX, dy: screen.minY).contains(point) }
            return tile.map { Found(thing: .window($0.window), workspace: workspace.name, frame: $0.rect.offsetBy(dx: screen.minX, dy: screen.minY)) }
        }
        return nil
    }

    /// Where the window is, on whichever workspace. The middle of the screen if it's beyond its edge (a column that is scrolled away). nil: it's gone
    func frame(of window: OpaqueWindowId) -> CGRect? {
        guard let workspace = picture.workspaces.first(where: { $0.windows.contains { $0.id == window } }), let screen = plan.screens[workspace.name]
        else { return nil }
        let tile = workspace.tiles(in: screen.size).first { $0.window.id == window }
        return tile?.rect.offsetBy(dx: screen.minX, dy: screen.minY) ?? CGRect(x: screen.midX, y: screen.midY, width: 0, height: 0)
    }
}

import Common
import CoreGraphics

/// A picture of the desk as it's drawn: what is under the mouse, and where a window is
struct DeskSurface {
    let picture: DeskPicture
    let plan: MapPlan

    struct Found {
        let window: WindowPicture
        let workspace: String
        let frame: CGRect
    }

    /// The window in front at the point
    func window(at point: CGPoint) -> Found? {
        for workspace in picture.workspaces {
            guard let screen = plan.screens[workspace.name], screen.contains(point) else { continue }
            let tile = workspace.tiles(in: screen.size).last { $0.rect.offsetBy(dx: screen.minX, dy: screen.minY).contains(point) }
            return tile.map { Found(window: $0.window, workspace: workspace.name, frame: $0.rect.offsetBy(dx: screen.minX, dy: screen.minY)) }
        }
        return nil
    }

    /// Where the window is on that workspace. The middle of the screen if it's beyond its edge (a column that is scrolled away). nil: it isn't there
    func frame(of window: OpaqueWindowId, on name: String) -> CGRect? {
        guard let screen = plan.screens[name], let workspace = picture.workspaces.first(where: { $0.name == name }),
              workspace.windows.contains(where: { $0.id == window })
        else { return nil }
        let tile = workspace.tiles(in: screen.size).first { $0.window.id == window }
        return tile?.rect.offsetBy(dx: screen.minX, dy: screen.minY) ?? CGRect(x: screen.midX, y: screen.midY, width: 0, height: 0)
    }
}

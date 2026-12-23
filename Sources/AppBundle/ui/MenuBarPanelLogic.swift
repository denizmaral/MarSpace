import AppKit
import Common

/// When and where the panel is: under the menu bar item, as high as its content, and never higher than what the screen has under
/// the item (what doesn't fit scrolls: see `MenuBarPanel`). In the coordinates of the screens: y goes up, and a screen
/// below or left of the main one has negative coordinates
enum MenuBarPanelFrame {
    /// Between the panel and the bottom of the visible area of its screen (the Dock, or the edge of the screen)
    static let bottomMargin: CGFloat = 8
    /// Between the panel and the left or right edge of the visible area
    static let sideMargin: CGFloat = 6
    static let gapUnderTheMenuBar: CGFloat = 2
    /// The header and a few lines of the rest: for a screen that has less under the item (it doesn't happen), and for
    /// an item that isn't on any screen
    static let minHeight: CGFloat = 200

    /// - Parameter top: the top edge of the panel
    /// - Parameter visibleFrame: of the screen that the panel opens on (without the menu bar and the Dock)
    static func maxHeight(top: CGFloat, visibleFrame: CGRect) -> CGFloat {
        max(minHeight, top - visibleFrame.minY - bottomMargin)
    }

    /// The top left corner stays where it is, the panel grows and shrinks at its bottom
    /// - Parameter size: what the content of the panel asks for
    static func frame(size: CGSize, topLeft: CGPoint, maxHeight: CGFloat) -> CGRect {
        let height = min(size.height, maxHeight)
        return CGRect(x: topLeft.x, y: topLeft.y - height, width: size.width, height: height)
    }

    /// Under the left edge of the item, like the menus of the menu bar, and inside the screen
    /// - Parameter item: nil: the panel opens by itself, at the launch. macOS may not have put the item into the menu bar yet, or
    ///   hide it: the panel opens under the right end of the menu bar
    static func topLeft(below item: CGRect?, width: CGFloat, visibleFrame: CGRect) -> CGPoint {
        let rightmost = visibleFrame.maxX - width - sideMargin
        let x = min(item?.minX ?? rightmost, rightmost)
        return CGPoint(x: max(visibleFrame.minX + sideMargin, x), y: (item?.minY ?? visibleFrame.maxY) - gapUnderTheMenuBar)
    }

    /// Whether the panel closes when another window gets the focus. Not while it has steps for the user to follow: System Settings,
    /// where they follow them, takes the focus
    static func closesWithoutFocus(mayControlWindows: Bool, _ procedure: WindowControlPermission.Procedure) -> Bool {
        mayControlWindows || procedure.steps.isEmpty
    }
}

/// The strip of the menu bar item, customized in the panel like a toolbar: workspaces are dragged into it, out of it and
/// within it (see `MenuBarPanel`). The order of the strip is the order of the favorites
enum StripWell {
    /// - Parameter strip: the favorites, or the workspaces that the strip shows without favorites: they become the
    ///   favorites, the dragged workspace joins them
    /// - Parameter other: the workspace that it's dropped before. nil: at the end
    static func favorites(dropping workspace: String, before other: String?, in strip: [String]) -> [String] {
        var result = strip.filter { $0 != workspace }
        result.insert(workspace, at: other.flatMap { result.firstIndex(of: $0) } ?? result.endIndex)
        return result
    }

    /// Dragged out of the strip. The last one gone: the strip shows every workspace with windows again
    static func favorites(removing workspace: String, from strip: [String]) -> [String] {
        strip.filter { $0 != workspace }
    }
}

/// What is dragged in the panel: a workspace (from the palette of all workspaces into the strip, or one of the strip
/// within it and out of it) or a window (to another workspace). A string: a type of its own would have to be declared
/// in the Info.plist
enum PanelDrag: Equatable {
    /// From the palette: into the strip
    case workspace(String)
    /// From the strip: to another place in it, or out of it (dropped on the palette, it isn't in the menu bar any
    /// more: a workspace of the palette that is dropped back there changes nothing)
    case stripWorkspace(String)
    case window(OpaqueWindowId)

    private static let workspacePrefix = "marspace-workspace:"
    private static let stripWorkspacePrefix = "marspace-strip-workspace:"
    private static let windowPrefix = "marspace-window:"

    var string: String {
        switch self {
            case .workspace(let name): Self.workspacePrefix + name
            case .stripWorkspace(let name): Self.stripWorkspacePrefix + name
            case .window(let id): Self.windowPrefix + id.description
        }
    }

    init?(_ string: String) {
        if string.hasPrefix(Self.workspacePrefix) {
            self = .workspace(String(string.dropFirst(Self.workspacePrefix.count)))
        } else if string.hasPrefix(Self.stripWorkspacePrefix) {
            self = .stripWorkspace(String(string.dropFirst(Self.stripWorkspacePrefix.count)))
        } else if string.hasPrefix(Self.windowPrefix), let id = UInt64(string.dropFirst(Self.windowPrefix.count)) {
            self = .window(OpaqueWindowId(id))
        } else {
            return nil
        }
    }

    /// The workspace that is dropped on the strip, wherever it comes from
    var droppedWorkspace: String? {
        switch self {
            case .workspace(let name), .stripWorkspace(let name): name
            case .window: nil
        }
    }
}

/// The keyboard in the open panel: a workspace's key focuses it, with Option the workspace is kept in the menu bar (or
/// not any more). The key is matched without the modifiers: Option types another character (Option-G is © on a Swiss
/// German keyboard)
enum PanelKeyAction: Equatable {
    case focus(String)
    case toggleFavorite(String)

    /// - Parameter workspaces: the names of the workspaces
    /// - Returns: nil for a key that isn't a workspace, and with ⌘ or ⌃ (shortcuts like ⌘Q)
    static func of(charactersIgnoringModifiers characters: String?, modifiers: NSEvent.ModifierFlags, workspaces: [String]) -> PanelKeyAction? {
        let modifiers = modifiers.intersection([.command, .control, .option])
        guard let key = characters?.uppercased(), !key.isEmpty, modifiers.isDisjoint(with: [.command, .control]),
              let workspace = workspaces.first(where: { $0.uppercased() == key })
        else { return nil }
        return modifiers.contains(.option) ? .toggleFavorite(workspace) : .focus(workspace)
    }

    static func of(_ event: NSEvent, workspaces: [String]) -> PanelKeyAction? {
        guard event.type == .keyDown else { return nil }
        return of(charactersIgnoringModifiers: event.charactersIgnoringModifiers, modifiers: event.modifierFlags, workspaces: workspaces)
    }
}

/// The windows of a workspace as panes of a small screen, in the tiles of the panel: one, two or three side by side, four
/// and more in a grid of four (the fourth pane counts the others)
enum PaneMap {
    /// - Returns: the panes from the top left corner of the screen, and how many windows the last pane stands for more
    static func panes(count: Int, in size: CGSize, gap: CGFloat) -> (rects: [CGRect], hidden: Int) {
        switch count {
            case ...0: return ([], 0)
            case 1 ... 3:
                let width = (size.width - gap * CGFloat(count - 1)) / CGFloat(count)
                return ((0 ..< count).map { CGRect(x: CGFloat($0) * (width + gap), y: 0, width: width, height: size.height) }, 0)
            default:
                let (width, height) = ((size.width - gap) / 2, (size.height - gap) / 2)
                let rects = [
                    CGRect(x: 0, y: 0, width: width, height: height), CGRect(x: width + gap, y: 0, width: width, height: height),
                    CGRect(x: 0, y: height + gap, width: width, height: height), CGRect(x: width + gap, y: height + gap, width: width, height: height),
                ]
                return (rects, count - 4)
        }
    }
}

/// What a style of the menu bar item tells about the workspaces, for the details of the style in the panel
enum MenuBarStyleEncoding: CaseIterable, Hashable {
    case names
    case windowCount
    case apps
    case monitors

    var title: String {
        switch self {
            case .names: "names"
            case .windowCount: "windows"
            case .apps: "apps"
            case .monitors: "monitors"
        }
    }
}

extension MenuBarStyle {
    var encodings: [MenuBarStyleEncoding] {
        switch self {
            case .systemText, .pills, .dots: [.names, .monitors]
            case .panes, .skyline: [.names, .windowCount, .monitors]
            case .shelf: [.names, .apps, .monitors]
            case .workspaceApps, .deck: [.names, .apps]
            case .map: [.names, .windowCount]
            case .dial: [.names]
        }
    }

    /// "names, windows, monitors"
    var encodingsText: String { encodings.map(\.title).joined(separator: ", ") }
}

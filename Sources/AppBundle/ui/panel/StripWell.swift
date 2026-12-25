/// The strip of the menu bar item, customized in the panel like a toolbar: workspaces are dragged into it, out of it and
/// within it (see ``StripEditor``). The order of the strip is the order of the favorites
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

/// A workspace that is dragged on the page about the menu bar item. A string: a type of its own would have to be declared in the Info.plist
enum StripDrag: Equatable {
    /// From the palette: into the strip
    case workspace(String)
    /// From the strip: to another place in it, or out of it (dropped on the palette, it isn't in the menu bar any
    /// more: a workspace of the palette that is dropped back there changes nothing)
    case stripWorkspace(String)

    private static let workspacePrefix = "marspace-workspace:"
    private static let stripWorkspacePrefix = "marspace-strip-workspace:"

    var string: String {
        switch self {
            case .workspace(let name): Self.workspacePrefix + name
            case .stripWorkspace(let name): Self.stripWorkspacePrefix + name
        }
    }

    init?(_ string: String) {
        if string.hasPrefix(Self.workspacePrefix) {
            self = .workspace(String(string.dropFirst(Self.workspacePrefix.count)))
        } else if string.hasPrefix(Self.stripWorkspacePrefix) {
            self = .stripWorkspace(String(string.dropFirst(Self.stripWorkspacePrefix.count)))
        } else {
            return nil
        }
    }

    /// Wherever it comes from
    var name: String {
        switch self {
            case .workspace(let name), .stripWorkspace(let name): name
        }
    }
}

import SwiftUI

/// What the map is drawn on. It says how the workspaces are arranged (see ``MapPlan``) and how large the words are
enum MapStage: Equatable {
    /// All of the map fits into the area of a window of this size. What the monitors show is large
    case window(CGSize, area: CGRect)
    /// Everything is as large as everything else, and in the order of the names: a workspace is found where it was, whichever has the focus.
    /// As high as it gets, with a margin around it
    case panel(width: CGFloat)

    /// What is behind the words
    var ground: Ink {
        switch self {
            case .window: .ground
            case .panel: .floating
        }
    }

    var words: MapWords {
        switch self {
            case .window: MapWords(monitor: .subtitle, name: .body14.weight(.semibold), apps: .caption13, spacing: 8)
            case .panel: MapWords(monitor: .micro, name: .caption13.weight(.semibold), apps: .micro, spacing: 5)
        }
    }
}

/// How the names on the map are written. How much room they have is in the ``MapPlan``
struct MapWords {
    let monitor: Font
    let name: Font
    let apps: Font
    /// Between the name of a workspace and its apps
    let spacing: CGFloat
}

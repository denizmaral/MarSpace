import Common

/// CRDT inspired tombstone-like status
///
/// The only difference between 'dead' and the windows that their app doesn't list is their cleanup policy:
/// 1. A window that isn't listed is never cleaned up
/// 2. dead is cleanuped up when we can guarantee that the screen is not locked
enum WindowLifeStatus {
    case dead // Closed windows OR Locked screen
    /// Its app doesn't list it: a native tab behind the one that is shown, which stands for it. macOS doesn't say it, see
    /// ``NativeWindows``. One that has a place of its own was a window before the user merged it
    case backgroundTab
    /// Its app doesn't list it: the macOS Space that is shown isn't the one of the window. E.g. every window of the desktop
    /// while the Space of a window in macOS fullscreen is shown
    case onHiddenSpace
    case alive

    var isInhabited: Bool {
        switch self {
            case .alive: true

            case .dead: false
            case .backgroundTab, .onHiddenSpace: false
        }
    }

    /// The user has it as a window of its own, whether it can be seen now or not
    var isWindowOfItsOwn: Bool {
        switch self {
            case .alive, .onHiddenSpace: true

            case .dead, .backgroundTab: false
        }
    }
}

/// TilingContainer tombstones
enum TilingContainerLifeStatus {
    /// Tombstone derived from WindowLifeStatus
    case deadOrInvisible
    /// must be flattened by normalization, but cannot since it contains half-dead children
    /// These types of containers must be transparent for ascensions and descensions
    /// These containers contain only a single alive child
    case mustBeFlattened
    case alive

    /// isInhabited is a building metaphore - mustBeFlattened contains a *single* stubborn tenant (child) that refuses to leave
    var isInhabited: Bool {
        switch self {
            case .mustBeFlattened: true
            case .alive: true

            case .deadOrInvisible: false
        }
    }
}

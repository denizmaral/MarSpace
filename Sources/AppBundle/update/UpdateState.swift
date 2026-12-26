import AppUpdate
import Foundation

/// How far MarSpace is with a new version
enum UpdateState: Equatable {
    case idle(LastCheck)
    /// The user asked. While MarSpace asks by itself, the state stays as it is: that can wait for hours for a network
    case checking
    case available(Release)
    /// - Parameter progress: 0 to 1
    case downloading(Release, progress: Double)
    /// Checked, and beside the installed app. It waits for a click: see ``InstallWait``
    case ready(StagedUpdate)
    /// MarSpace is about to quit
    case installing(StagedUpdate)
    case failed(UpdateFailure, ReleaseVersion)

    enum LastCheck: Equatable {
        case never
        case upToDate(Date)
        case failed(ReleaseFeedError, Date)
        case needsNewerMacOS(ReleaseVersion, MacOSVersion)
    }

    /// What a new version waits for, or what went wrong with it: the panel shows it too
    var isAboutANewVersion: Bool {
        switch self {
            case .idle, .checking: false
            case .available, .downloading, .ready, .installing, .failed: true
        }
    }

    /// What is done after the windows are back on the screen, however MarSpace quits
    var exitAction: ExitAction {
        switch self {
            case .installing(let update): .swapAndRelaunch(update)
            case .ready(let update): .discard(update) // The user didn't ask for it yet
            // What `.downloading` has on the disk by then is in a folder that macOS empties. An image that is mounted just then stays, unseen, until the Mac restarts
            case .idle, .checking, .available, .downloading, .failed: .nothing
        }
    }
}

enum ExitAction: Equatable {
    case nothing
    case discard(StagedUpdate)
    case swapAndRelaunch(StagedUpdate)
}

enum UpdateFailure: Error, Equatable {
    case install(InstallFailure)
    /// MarSpace quit for the new version and came back as the old one: the last check or the swap failed, or macOS didn't open the new app.
    /// The log of the process that saw it says which
    case cameBack
}

/// Why a click doesn't restart MarSpace now
enum InstallWait: Equatable {
    /// All windows are found again after the start, but not in which Space they are: a window in macOS fullscreen would lose its place
    case fullscreenSpace

    /// nil: now
    init?(showsFullscreenSpace: Bool) {
        guard showsFullscreenSpace else { return nil }
        self = .fullscreenSpace
    }
}

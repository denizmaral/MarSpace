import AppKit
import Common

/// What the user should know about the settings on the disk
enum SettingsFileNotice: Hashable {
    /// All is fine again
    case restoredFromBackup(damagedFile: String)
    case notRead(reason: String)
    case notSaved(reason: String)

    /// The settings in use aren't those on the disk
    var isProblem: Bool {
        switch self {
            case .restoredFromBackup: false
            case .notRead, .notSaved: true
        }
    }

    var message: String {
        switch self {
            case .restoredFromBackup(let damagedFile): "The settings were damaged, the last good settings were restored. The damaged file is kept at \(damagedFile)"
            case .notRead(let reason): "\(reason). The default settings are used meanwhile. The file is never overwritten: a change in the settings keeps it aside."
            case .notSaved(let reason): "The settings can't be saved: \(reason)"
        }
    }
}

/// The settings on the disk. The first launch starts with ``Settings/defaults``. A damaged settings file is replaced by the backup;
/// settings that can't be read at all are not overwritten, the defaults are used meanwhile. `dryRun`: nothing is written
@MainActor
func loadSettings(store: SettingsRepository = .applicationSupport, dryRun: Bool = false) -> (settings: Settings, notice: SettingsFileNotice?) {
    switch store.load(repair: !dryRun) {
        case .loaded(let settings):
            return (settings, nil)
        case .restoredFromBackup(let settings, let damaged):
            return (settings, .restoredFromBackup(damagedFile: damaged.path))
        case .unreadable(let reason):
            return (.defaults, .notRead(reason: reason))
        case .none:
            if !dryRun {
                do {
                    try store.save(.defaults)
                } catch {
                    return (.defaults, .notSaved(reason: error.localizedDescription))
                }
            }
            return (.defaults, nil)
    }
}

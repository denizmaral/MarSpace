import AppKit
import Common

struct ReloadConfigCommand: Command {
    let args: ReloadConfigCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let result = await reloadConfig_nonCancellable(args: args)
        if !result.stdout.isEmpty {
            io.out(result.stdout)
        }
        if !result.stderr.isEmpty {
            io.err(result.stderr)
        }
        return .from(bool: result.isOk)
    }
}

struct ReloadConfigResult: Equatable {
    let isOk: Bool
    let stdout: String
    let stderr: String

    /// - Parameter errors: the problems of the settings
    /// - Parameter warnings: what happened to the settings file, e.g. it was damaged and the backup was read
    /// - Parameter warningsAsErrors: `--warnings-as-errors`, e.g. for a script that must not go on with other settings
    ///   than the saved ones
    init(errors: [String], warnings: [String], warningsAsErrors: Bool) {
        let failures = warningsAsErrors ? warnings + errors : errors
        isOk = failures.isEmpty
        stdout = failures.joined(separator: "\n\n")
        stderr = warningsAsErrors ? "" : warnings.joined(separator: "\n\n")
    }
}

/// Loads the settings and applies them
@MainActor func reloadConfig_nonCancellable(args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: [])) async -> ReloadConfigResult {
    let loaded = await SettingsStore.shared.load(dryRun: args.dryRun)
    let errors = loaded.problems.map(\.description)
    let warnings = [loaded.notice?.message].filterNotNil()
    if !args.noGui {
        let lines = warnings + errors
        MessageModel.shared.message = lines.isEmpty
            ? nil
            : Message(description: "\(aeroSpaceAppName) Settings", body: lines.joined(separator: "\n\n"))
    }
    return ReloadConfigResult(errors: errors, warnings: warnings, warningsAsErrors: args.warningsAsErrors)
}

/// Applies a compiled config, by what changed (dev-docs/settings-architecture.md): the hotkeys of keys that no mode uses
/// anymore are removed and new ones registered (the others stay: their commands are looked up when they fire), the login
/// item changes only when "open at login" does. The next refresh session lays the windows out
@MainActor func applyConfig_nonCancellable(_ newConfig: Config) async {
    let oldConfig = config
    config = newConfig
    removeHotkeys(notIn: Set(newConfig.modes.values.flatMap(\.bindings.keys)))
    // The active mode may be gone (removed in the window of MarSpace): its shortcuts are, and the one that leaves it too
    await activateMode_nonCancellable(activeMode.map { newConfig.modes[$0] != nil ? $0 : mainModeId })
    if newConfig.startAtLogin != oldConfig.startAtLogin || !isLoginItemSynced {
        isLoginItemSynced = true
        syncStartAtLogin()
    }
    syncFocusFollowsMouse(config)
    UpdateController.shared.follow(newConfig.updatePolicy)
}

/// The login item is synced with the first config of the run (the settings may have changed while MarSpace wasn't running)
@MainActor private var isLoginItemSynced = false

import AppKit
import Common
import Observation
import os

private let settingsLogger = Logger(subsystem: aeroSpaceAppId, category: "settings")

/// The one owner of the settings (dev-docs/settings-architecture.md). Nothing else holds or writes them: the window
/// of MarSpace, `reload-config`, the startup and a change of the keyboard layout all go through it.
///
/// A change is a transaction (``update(_:_:)``): it registers its undo, the problems are known right away, and the result
/// is saved and applied to the engine shortly after the last change (a slider that is dragged applies its final value).
/// Invalid parts are left out until they are fixed: nothing the user did is lost
@MainActor
@Observable
final class SettingsStore {
    /// Tests never touch the settings of the user, nor the engine through it
    static let shared = SettingsStore(
        repository: isUnitTest ? nil : .applicationSupport,
        applyToEngine: { if !isUnitTest { await applySettingsToEngine($0) } },
        runWindowRule: { if !isUnitTest { await runChangedWindowRuleInSession($0) } },
    )

    /// Writing goes through ``update(_:_:)``: a change made through a binding of the window of MarSpace is a transaction too
    var settings: Settings {
        get { current }
        set { update { $0 = newValue } }
    }

    /// What the window shows of the compiled settings. The config is made again for the engine, when they are applied
    private(set) var compiled: Compiled

    struct Compiled {
        let problems: [SettingsProblem]
        let shortcuts: ShortcutTable
        /// How many window rules can run. One that has no action yet isn't among them
        let runnableRules: Int
        /// Each row of the window looks its problems up, without a pass over all of them
        private let problemsByPlace: [SettingsPlace: [SettingsProblem]]

        @MainActor
        init(_ settings: Settings) {
            let config: Config
            (config, problems, shortcuts) = settings.compile()
            runnableRules = config.onWindowDetected.count
            problemsByPlace = Dictionary(grouping: problems, by: \.place)
        }

        func problems(at place: SettingsPlace) -> [SettingsProblem] { problemsByPlace[place] ?? [] }

        func problems(of claim: ShortcutTable.Claim) -> [SettingsProblem] {
            switch claim.source {
                case .shortcut(let id): problems(at: .shortcut(id))
                case .workspace: [] // Those of all workspaces are at ``SettingsPlace/workspaceShortcuts``
            }
        }
    }

    /// Why the settings in use aren't those on the disk, until a save or a load works
    private(set) var fileProblem: SettingsFileNotice? = nil

    /// The last removal (a rule, a shortcut, a workspace, …): the window of MarSpace offers to undo it for a while
    var removal: Removal? { lastRemoval.value }
    private let lastRemoval = ForAWhile<Removal>()

    struct Removal: Equatable {
        /// For the Edit menu: "Undo Delete Rule"
        let actionName: String
        /// For the banner: "Rule deleted"
        let message: String
    }

    /// The undo manager of the window of MarSpace: ⌘Z, ⇧⌘Z and the Edit menu
    @ObservationIgnored weak var undoManager: UndoManager? {
        didSet { assignments = [] } // Only the steps of the window before needed them
    }
    /// What shortcuts assigned since the window of MarSpace was opened, in the order they came. An undo step restores the settings
    /// from before its edit, and the later ones of these are made again: they aren't a part of the edit (see ``UndoStep``).
    /// Kept until the next window or load: a step registered after that needs none of them, so dropping them only frees memory
    @ObservationIgnored private var assignments: [Assignment] = []

    fileprivate struct Assignment {
        let bundleId: String
        let workspace: String
        /// Of the rule, if the assignment makes one. The same each time it's made again: an open editor keeps its rule
        let newRuleId = IdentifiedList<Settings.WindowRule>.ID()
    }

    private struct UndoStep {
        let settings: Settings
        /// How many of the assignments are in the settings
        let assignmentCount: Int
        let actionName: String
    }

    private var current: Settings
    private let repository: SettingsRepository?
    private let applyToEngine: @MainActor (Settings) async -> Void
    private let runWindowRule: @MainActor (IdentifiedList<Settings.WindowRule>.ID) async -> Void
    /// The disk doesn't have a change: it waits for ``commitTask``, or it couldn't be saved. Only a save that worked ends it, or
    /// a load, which takes the settings of the disk
    @ObservationIgnored private var hasUnsavedChange = false
    @ObservationIgnored private var commitTask: Task<(), any Error>? = nil
    @ObservationIgnored private var editBurst: Task<(), any Error>? = nil

    /// - Parameters:
    ///   - repository: where the settings are saved. nil: not saved (tests)
    ///   - runWindowRule: see ``finishedEditing(windowRule:)``
    init(
        settings: Settings = Settings(),
        repository: SettingsRepository?,
        applyToEngine: @escaping @MainActor (Settings) async -> Void,
        runWindowRule: @escaping @MainActor (IdentifiedList<Settings.WindowRule>.ID) async -> Void = { _ in },
    ) {
        current = settings
        compiled = Compiled(settings)
        self.repository = repository
        self.applyToEngine = applyToEngine
        self.runWindowRule = runWindowRule
    }

    // MARK: Changes

    /// The only way to change the settings.
    /// - Parameter actionName: for the Edit menu ("Undo Delete Rule"). nil: the changes of a burst (typing, dragging a
    ///   slider) are one undo step
    func update(_ actionName: String? = nil, _ change: (inout Settings) -> Void) {
        var value = current
        change(&value)
        guard value != current else { return }
        let before = current
        set(value)
        if let actionName {
            registerUndo(before, actionName)
        } else {
            if editBurst == nil { registerUndo(before, "Change") }
            editBurst?.cancel()
            editBurst = Task.startUnstructured { @MainActor in
                try await Task.sleep(for: .seconds(1))
                self.editBurst = nil
            }
        }
    }

    /// Removes something. The window of MarSpace offers to undo it (and ⌘Z does)
    /// - Parameters:
    ///   - actionName: for the Edit menu, e.g. "Delete Rule"
    ///   - message: for the banner, e.g. "Rule deleted"
    func removing(_ actionName: String, _ message: String, _ change: (inout Settings) -> Void) {
        let before = current
        update(actionName, change)
        guard current != before else { return }
        lastRemoval.show(Removal(actionName: actionName, message: message))
    }

    /// The Undo button of the banner
    func undoRemoval() {
        guard let removal, let undoManager, undoManager.canUndo, undoManager.undoActionName == removal.actionName else { return }
        undoManager.undo()
    }

    private func set(_ value: Settings) {
        current = value
        compiled = Compiled(value)
        hasUnsavedChange = true
        scheduleCommit()
    }

    private func restore(_ step: UndoStep) {
        let undone = current
        var value = step.settings
        for assignment in assignments.dropFirst(step.assignmentCount) { value.make(assignment) }
        set(value)
        lastRemoval.clear()
        registerUndo(undone, step.actionName) // The redo, while undoing
    }

    /// - Parameter settings: from before the edit
    private func registerUndo(_ settings: Settings, _ actionName: String) {
        let step = UndoStep(settings: settings, assignmentCount: assignments.count, actionName: actionName)
        undoManager?.registerUndo(withTarget: self) { store in store.restore(step) }
        undoManager?.setActionName(actionName)
    }

    /// The user moved a window of the app to a workspace with a shortcut: see ``Settings/assign(_:toWorkspace:newRuleId:)``. Not
    /// an edit of the window of MarSpace: ⌘Z there doesn't take it back
    func assign(_ bundleId: String, toWorkspace workspace: String) {
        let assignment = Assignment(bundleId: bundleId, workspace: workspace)
        if undoManager != nil { assignments.append(assignment) }
        var value = current
        value.make(assignment)
        if value != current { set(value) }
    }

    // MARK: Saving and applying

    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task.startUnstructured { @MainActor in
            try await Task.sleep(for: .milliseconds(250))
            self.commitTask = nil // It isn't canceled by its own save
            await self.commit()
        }
    }

    /// Saves and applies the current settings, now instead of after the wait
    /// - Returns: false if they can't be saved: they aren't applied either
    @discardableResult
    private func commit() async -> Bool {
        guard save() else { return false }
        await applyToEngine(current)
        return true
    }

    private func save() -> Bool {
        commitTask?.cancel()
        commitTask = nil
        do {
            try repository?.save(current)
            hasUnsavedChange = false
            fileProblem = nil
            return true
        } catch {
            let problem = SettingsFileNotice.notSaved(reason: error.localizedDescription)
            // Once: the window and the menu bar item show it as long as it lasts
            if problem != fileProblem { MessageModel.shared.message = Message(description: "\(aeroSpaceAppName) Settings", body: problem.message) }
            fileProblem = problem
            return false
        }
    }

    /// MarSpace quits: a change that waits for its save doesn't wait any longer, and one that couldn't be saved is tried once more. It isn't applied, the engine
    /// ends too. If it can't be saved, it's lost, and MarSpace quits all the same: only the log tells it
    func saveBeforeQuit() {
        guard hasUnsavedChange else { return }
        let start = ContinuousClock.now
        let isSaved = save()
        let message = "settings before the quit: saved=\(isSaved) ms=\((ContinuousClock.now - start).milliseconds)"
        if isSaved {
            settingsLogger.notice("\(message, privacy: .public)")
        } else {
            settingsLogger.error("\(message, privacy: .public): the last change is lost. \(self.fileProblem?.message ?? "", privacy: .public)")
        }
    }

    /// The user changed a window rule in the window of MarSpace and closed its editor: the rule runs on the open windows that
    /// it matches (``runChangedWindowRule(_:)``). An unsaved change is saved and applied first: the rule runs as it is now, or not at all. Not
    /// for the other changes of a rule (undo, ``assign(_:toWorkspace:)``, `reload-config`): they don't move the windows
    func finishedEditing(windowRule id: IdentifiedList<Settings.WindowRule>.ID) async {
        if hasUnsavedChange {
            guard await commit() else { return }
        }
        await runWindowRule(id)
    }

    /// Loads the settings from the disk and applies them right away: the startup, `reload-config`. An unsaved change
    /// is saved first, and if it can't be, the settings stay as they are: the disk doesn't have it. Not undoable: the undo of the window
    /// is cleared. A dry run only reads them
    func load(dryRun: Bool) async -> (problems: [SettingsProblem], notice: SettingsFileNotice?) {
        if !dryRun, hasUnsavedChange {
            guard save() else { return (compiled.problems, fileProblem) }
        }
        let loaded = loadSettings(store: repository ?? .applicationSupport, dryRun: dryRun)
        let loadedCompiled = Compiled(loaded.settings)
        if dryRun { return (loadedCompiled.problems, loaded.notice) }
        fileProblem = loaded.notice.flatMap { $0.isProblem ? $0 : nil }
        current = loaded.settings
        hasUnsavedChange = false
        compiled = loadedCompiled
        lastRemoval.clear()
        undoManager?.removeAllActions() // Nothing of the window is meaningful for the settings of the disk
        assignments = [] // Only its steps needed them
        await applyToEngine(current)
        return (compiled.problems, loaded.notice)
    }

    /// The same settings compile to other keys: the keyboard layout of macOS changed
    func reapply() async {
        compiled = Compiled(current)
        await applyToEngine(current)
    }
}

extension Settings {
    fileprivate mutating func make(_ assignment: SettingsStore.Assignment) {
        assign(assignment.bundleId, toWorkspace: assignment.workspace, newRuleId: assignment.newRuleId)
    }
}

/// The compiled settings become the configuration of the engine. The next refresh session lays the windows out
@MainActor
func applySettingsToEngine(_ settings: Settings) async {
    let (config, _, _) = settings.compile()
    await applyConfig_nonCancellable(config)
    scheduleCancellableCompleteRefreshSession(.settingsChanged) // Gaps, border, layout
}

/// See ``SettingsStore/finishedEditing(windowRule:)``. Nothing runs while MarSpace is disabled
@MainActor
private func runChangedWindowRuleInSession(_ ruleId: UUID) async {
    guard let token: RunSessionGuard = .isServerEnabled else { return }
    _ = try? await runLightSession(.settingsChanged, token) { await runChangedWindowRule(ruleId) }
}

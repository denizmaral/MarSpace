import Common
import Observation

/// Which rule is open beside the list. One that was changed runs on the open windows too once it's closed: while it's edited it would
/// throw them around
@MainActor
@Observable
final class RulesModel {
    typealias RuleID = IdentifiedList<Settings.WindowRule>.ID

    enum Subject: Hashable {
        case rule(RuleID)
        case event(AutomationEvent)
    }

    private var opened: Subject? = nil
    /// The rule that is open, as it was before
    private var before: Settings.WindowRule? = nil

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let runOnOpenWindows: @MainActor (RuleID) -> Void

    init(store: SettingsStore, runOnOpenWindows: @escaping @MainActor (RuleID) -> Void) {
        self.store = store
        self.runOnOpenWindows = runOnOpenWindows
    }

    /// nil also once the rule is gone (it was removed, or its making was undone)
    var open: Subject? {
        if case .rule(let id) = opened, store.settings.windowRules[id: id] == nil { nil } else { opened }
    }

    /// It will run on the open windows
    var isChanged: Bool { changedRule != nil }

    private var changedRule: RuleID? {
        guard case .rule(let id) = opened, let rule = store.settings.windowRules[id: id], rule != before else { return nil }
        return id
    }

    func show(_ subject: Subject) {
        finish()
        if case .rule(let id) = subject { before = store.settings.windowRules[id: id] }
        (open == nil ? Motion.travel : .surface).run { opened = subject }
    }

    func close() {
        finish()
        Motion.back.run { opened = nil }
    }

    private func finish() {
        let changed = changedRule
        before = nil
        if let changed { runOnOpenWindows(changed) }
    }

    // MARK: Changes

    /// - Parameter app: nil: the rule is for the windows of all apps
    func addRule(for app: String?) {
        let id = RuleID()
        store.update("Add Rule") { $0.windowRules.append(Settings.WindowRule(condition: .init(appBundleId: app)), id: id) }
        show(.rule(id))
    }

    /// The windows of the app open there from now on, and those that are open go there
    func open(_ app: String, on workspace: String) {
        var id: RuleID? = nil
        store.update("Add App") { id = $0.assign(app, toWorkspace: workspace) }
        if let id { runOnOpenWindows(id) }
    }

    /// - Parameter index: in the list without it
    func move(_ id: RuleID, to index: Int) {
        store.update("Move Rule") { settings in
            guard let from = settings.windowRules.index(of: id) else { return }
            settings.windowRules.move(fromOffsets: [from], toOffset: index > from ? index + 1 : index)
        }
    }

    func remove(_ id: RuleID) {
        if opened == .rule(id) { Motion.back.run { (opened, before) = (nil, nil) } }
        store.removing("Delete Rule", "Rule deleted") { $0.windowRules[id: id] = nil }
    }
}

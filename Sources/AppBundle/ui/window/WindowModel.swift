import Common
import Observation
import SwiftUI

/// Where the user is in the window. What is on the workspaces belongs to ``Desk``, the settings to ``SettingsStore``. Lives as long as the
/// window, and with it the watch on the places of all windows
@MainActor
@Observable
final class WindowModel {
    private(set) var place: WindowPlace
    private var opened: String? = nil {
        didSet { titles = opened == nil ? nil : titles ?? desk.watchTitles() }
    }
    /// The windows have their titles from close by
    @ObservationIgnored private var titles: DeskTitlesWatch? = nil
    /// What is asked for on the map, beside a workspace, or in the search
    private let requests = DeskRequests()
    /// Why the last of them didn't happen
    var refusal: String? { requests.refusal }
    /// ⌘K, or what a shortcut or a rule is to do. nil: it isn't open
    private(set) var search: SearchModel? = nil
    private(set) var isHealthShown = false
    /// The setting that the user came for, until its page has scrolled to it
    private(set) var sought: SettingItem? = nil
    let store: SettingsStore
    let updates: UpdateController
    let keyboard: KeyboardModel
    let rules: RulesModel
    /// Carries the windows from one place to another
    @ObservationIgnored let hand: Hand
    @ObservationIgnored private let desk: Desk
    @ObservationIgnored private let watch: DeskWatch

    init(desk: Desk = .shared, store: SettingsStore = .shared, updates: UpdateController = .shared, place: WindowPlace = .workspaces) {
        self.place = place
        self.store = store
        self.updates = updates
        self.desk = desk
        hand = Hand(desk: desk) { [requests] in try await requests.perform($0) }
        keyboard = KeyboardModel(store: store, pauseHotkeys: setHotkeysPaused)
        rules = RulesModel(store: store) { rule in Task.startUnstructured { @MainActor in await store.finishedEditing(windowRule: rule) } }
        // A workspace is never drawn larger than the largest monitor
        let monitors = desk.picture.monitors.map(\.size)
        watch = desk.watch(.all, pixels: CGSize(width: monitors.map(\.width).max() ?? 0, height: monitors.map(\.height).max() ?? 0))
    }

    /// The workspace that the camera is close to. nil: the whole map
    func closeTo(_ picture: DeskPicture) -> WorkspacePicture? {
        place == .look ? picture.workspaceOfTheLook : open(picture)
    }

    /// The map has the gaps that are set, before the engine has them
    func showGaps() {
        desk.layOut(with: store.settings.appearance.gaps.runtimeGaps, for: watch)
    }

    /// An empty workspace may be gone from one moment to the next
    func open(_ picture: DeskPicture) -> WorkspacePicture? {
        opened.flatMap { name in picture.workspaces.first { $0.name == name } }
    }

    /// Something is open that a step back leaves
    func isClose(_ picture: DeskPicture) -> Bool {
        closeWhatIsOpen != nil || open(picture) != nil
    }

    /// What is open beside a page. nil: nothing
    private var closeWhatIsOpen: (() -> Void)? {
        if place == .shortcuts, keyboard.open != nil { return keyboard.close }
        if place == .rules, rules.open != nil { return rules.close }
        return nil
    }

    func go(to place: WindowPlace) { go(to: place, for: nil) }

    /// Its place can be higher than the window
    func go(toSetting item: SettingItem) { go(to: item.section.place, for: item) }

    private func go(to place: WindowPlace, for item: SettingItem?) {
        sought = item // Before the place: the page that comes in looks for it once, when it's made
        if place == self.place, opened == nil { return }
        closeWhatIsOpen?()
        (place == .look ? Motion.travel : .back).run {
            self.place = place
            opened = nil
            requests.forgetTheRefusal()
        }
    }

    func hasFoundTheSetting() { sought = nil }

    func comeCloser(to workspace: String) {
        Motion.travel.run {
            place = .workspaces
            opened = workspace
            requests.forgetTheRefusal()
        }
    }

    func toggleSearch() {
        show(search == nil ? SearchModel(.everything(store), desk: desk) { [weak self] in self?.open($0) } : nil)
    }

    /// The search with everything that a shortcut or a rule can do
    /// - Parameter previous: what is to be replaced
    func chooseAction(for context: ActionContext, insteadOf previous: Action? = nil, _ choose: @escaping (Action) -> Void) {
        show(SearchModel(.actions(store, context, mode: keyboard.mode, previous: previous), desk: desk) { [weak self] found in
            guard let self, case .action(let action) = found else { return }
            leaveSearch()
            choose(action)
        })
    }

    private func show(_ search: SearchModel?) {
        keyboard.stopRecording() // It would take what is typed
        Motion.surface.run {
            isHealthShown = false
            self.search = search
        }
    }

    private func leaveSearch() {
        Motion.leave.run { search = nil }
    }

    func toggleHealth() {
        Motion.surface.run { isHealthShown.toggle() }
    }

    func showHealth() {
        if !isHealthShown { toggleHealth() }
    }

    /// Where it can be put right
    func show(_ place: SettingsPlace) {
        isHealthShown = false
        switch place {
            case .workspace: go(toSetting: .persistentWorkspaces)
            case .workspaceShortcuts:
                go(to: .shortcuts)
                keyboard.show(.workspaces)
            case .modes: go(to: .shortcuts)
            case .shortcut(let id):
                for mode in store.settings.modes {
                    if let shortcut = mode.shortcuts[id: id] { return show(shortcut.chord, mode: mode.name) }
                }
            case .windowRule(let id): show(rule: id)
            case .automation(let event):
                go(to: .rules)
                rules.show(.event(event))
        }
    }

    /// A window and a workspace on the screen, everything else in this window
    private func open(_ found: Search.Target) {
        leaveSearch()
        switch found {
            case .window(let id): run(.goToWindow(id))
            case .workspace(let name): run(.goToWorkspace(name))
            case .setting(let item): go(toSetting: item)
            case .shortcut(let id): show(.shortcut(id))
            case .rule(let id): show(rule: id)
            case .action: break // Only `chooseAction` offers them
            case .binding, .run: break // Only the search over all apps does them: here the window of MarSpace is in front
        }
    }

    func show(_ chord: KeyChord, mode: String = mainModeId) {
        go(to: .shortcuts)
        keyboard.show(mode: mode)
        keyboard.show(.chord(chord))
    }

    func show(rule: RulesModel.RuleID) {
        go(to: .rules)
        rules.show(.rule(rule))
    }

    /// One step, whatever is open
    /// - Returns: whether there was one
    @discardableResult
    func stepBack() -> Bool {
        if hand.held != nil {
            hand.putBack()
        } else if search != nil {
            toggleSearch()
        } else if isHealthShown {
            toggleHealth()
        } else if let closeWhatIsOpen {
            closeWhatIsOpen()
        } else if opened != nil {
            Motion.back.run {
                opened = nil
                requests.forgetTheRefusal()
            }
        } else if place != .workspaces {
            go(to: .workspaces)
        } else {
            return false
        }
        return true
    }

    /// - Returns: whether the key was for the window
    func press(_ key: WindowKey) -> Bool {
        if key == .escape { return stepBack() }
        guard place == .workspaces, search == nil, !isHealthShown else { return false }
        let picture = desk.picture
        switch key {
            case .escape: return false
            case .left: return goBeside(-1, picture)
            case .right: return goBeside(1, picture)
            case .return:
                guard let workspace = open(picture) else { return false }
                run(.goToWorkspace(workspace.name))
            case .workspace(let key):
                guard let workspace = picture.workspaces.first(where: { key.means($0.name) }) else { return false }
                comeCloser(to: workspace.name)
        }
        return true
    }

    /// The workspace beside the one that is open, as one reads the map. After the last one comes the first one
    private func goBeside(_ step: Int, _ picture: DeskPicture) -> Bool {
        let order = MapPlan.order(picture)
        guard let index = open(picture).flatMap({ order.firstIndex(of: $0.name) }), let name = order.get(wrappingIndex: index + step) else { return false }
        comeCloser(to: name)
        return true
    }

    /// The window closes. A rule that was changed runs, and MarSpace has its shortcuts back
    func close() {
        hand.letGo()
        closeWhatIsOpen?()
        keyboard.stopRecording()
    }

    func run(_ action: DeskAction) { requests.start(action) }
}

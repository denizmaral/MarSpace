import Common
import Observation
import SwiftUI

/// What the bar of the window leads to
enum WindowPlace: String, CaseIterable, Identifiable {
    case workspaces, shortcuts, rules, look, behavior

    var id: Self { self }

    var title: String {
        switch self {
            case .workspaces: "Workspaces"
            case .shortcuts: "Shortcuts"
            case .rules: "Rules"
            case .look: "Look"
            case .behavior: "Behavior"
        }
    }

    var symbol: String {
        switch self {
            case .workspaces: "square.grid.2x2"
            case .shortcuts: "keyboard"
            case .rules: "macwindow"
            case .look: "paintbrush"
            case .behavior: "slider.horizontal.3"
        }
    }
}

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
    /// Why the last thing that was asked for didn't happen, wherever it was asked for: on the map, beside a workspace, in the search
    var refusal: String? { lastRefusal.value }
    private let lastRefusal = ForAWhile<String>()
    /// ⌘K. nil: it isn't open
    private(set) var search: SearchModel? = nil
    private(set) var isHealthShown = false
    let store: SettingsStore
    let keyboard: KeyboardModel
    let rules: RulesModel
    /// Carries the windows from one workspace to another
    @ObservationIgnored private(set) lazy var hand = Hand(desk: desk) { [weak self] in try await self?.perform($0) }
    @ObservationIgnored private let desk: Desk
    @ObservationIgnored private let watch: DeskWatch

    init(desk: Desk = .shared, store: SettingsStore = .shared, place: WindowPlace = .workspaces) {
        self.place = place
        self.store = store
        self.desk = desk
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

    func go(to place: WindowPlace) {
        if place == self.place, opened == nil { return }
        closeWhatIsOpen?()
        (place == .look ? Motion.travel : .back).run {
            self.place = place
            opened = nil
            lastRefusal.clear()
        }
    }

    func comeCloser(to workspace: String) {
        Motion.travel.run {
            place = .workspaces
            opened = workspace
            lastRefusal.clear()
        }
    }

    func toggleSearch() {
        Motion.surface.run {
            isHealthShown = false
            search = search == nil ? SearchModel(.everything(store), desk: desk) { [weak self] in self?.open($0) } : nil
        }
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
            case .workspace: go(to: SettingItem.persistentWorkspaces.section.place)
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
        Motion.leave.run { search = nil }
        switch found {
            case .window(let id): run(.goToWindow(id))
            case .workspace(let name): run(.goToWorkspace(name))
            case .setting(let item): go(to: item.section.place)
            case .shortcut(let chord, let mode): show(chord, mode: mode)
            case .rule(let id): show(rule: id)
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
                lastRefusal.clear()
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
            case .character(let character):
                guard let workspace = picture.workspaces.first(where: { $0.name.uppercased() == character }) else { return false }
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

    func run(_ action: DeskAction) {
        Task.startUnstructured { @MainActor [weak self] in try await self?.perform(action) }
    }

    private func perform(_ action: DeskAction) async throws {
        let result = try await action.run()
        if let result, result.exitCode.rawValue != EXIT_CODE_ZERO {
            lastRefusal.show(result.stderr.joined(separator: "\n"))
        } else {
            lastRefusal.clear()
        }
    }
}

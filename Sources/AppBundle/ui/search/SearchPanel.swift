import AppKit
import Common
import SwiftUI

/// The search over all apps: opened from anywhere with the shortcut of the action, it goes to a window or a workspace, or does what a shortcut
/// can do. MarSpace doesn't become the active app for it, so Escape leaves everything as it was. The panel exists only while it's open
@MainActor
final class SearchPanel: NSObject, NSWindowDelegate {
    static let shared = SearchPanel()

    private(set) var model: SearchModel? = nil
    private var window: NSPanel? = nil
    /// The keys that follow the shortcut are typed into it: a fast typist presses the next one a tenth of a second later. What it takes:
    /// `dev-docs/window-architecture.md`, "Measured"
    private static let slowOpening: Duration = .milliseconds(100)

    private override init() {}

    /// The same shortcut closes it
    func toggle(_ store: SettingsStore = .shared) {
        if model == nil { open(store) } else { close() }
    }

    private func open(_ store: SettingsStore) {
        let start = ContinuousClock.now
        let mode = activeMode ?? mainModeId
        let model = SearchModel(.desk(store, mode: mode)) { [weak self] target in self?.open(target, store, mode: mode) }
        self.model = model
        if isUnitTest { return }
        let window = makeWindow(for: model)
        BorrowedKeyboard.shared.take(for: .search)
        window.makeKeyAndOrderFront(nil)
        self.window = window
        logOpening("search panel", since: start, limit: Self.slowOpening)
    }

    private func makeWindow(for model: SearchModel) -> NSPanel {
        let screen = globalFocus.workspace.workspaceMonitorInfo.visibleRect
        let window = SearchPanelWindow()
        window.delegate = self
        // As large as the search can get: it's empty where nothing is drawn, a click there goes to what is under it
        window.contentView = NSHostingView(rootView: SearchView(model: model)
            .tint(.colorOfTheUser)
            .padding(.top, SearchPanelWindow.shadow)
            .frame(width: SearchPanelWindow.size.width, height: SearchPanelWindow.size.height, alignment: .top)
            .onExitCommand { [weak self] in self?.close() })
        window.setFrame(SearchPanelWindow.frame(on: screen, mainMonitorHeight: mainMonitorInfo.height), display: false)
        return window
    }

    func close(_ closing: BorrowedKeyboard.Closing = .byTheUser) {
        guard model != nil else { return }
        model = nil
        guard let window else { return }
        self.window = nil
        BorrowedKeyboard.shared.giveBack(from: .search, closing)
        window.delegate = nil
        window.orderOut(nil)
        window.contentView = nil
        resetFocusFollowsMouse(because: "the search was closed") // The mouse may be over another window by now
    }

    private func open(_ target: Search.Target, _ store: SettingsStore, mode: String) {
        close()
        switch target {
            case .window(let id): DeskAction.goToWindow(id).start()
            case .workspace(let name): DeskAction.goToWorkspace(name).start()
            case .binding(let chord):
                run("the shortcut \(KeyLabels.symbols(chord))") { store.compiled.shortcuts.winner(chord, inMode: mode)?.binding?.commands }
            case .run(let action): run("the action \(ActionKind(action).rawValue)") { action.command.cmdOrNil }
            case .setting, .shortcut, .rule, .action: break // They aren't on the desk
        }
    }

    /// The panel is gone: why nothing happened is only in the log
    private func run(_ what: String, _ commands: @escaping @MainActor () -> Shell<any Command>?) {
        Task.startUnstructured { @MainActor in
            guard let token: RunSessionGuard = .isServerEnabled else { return windowsLogger.notice("search: \(what, privacy: .public) isn't done, MarSpace is off") }
            try await runShortcut(token) {
                let commands = commands()
                if commands == nil { windowsLogger.error("search: \(what, privacy: .public) isn't done, it has no command") }
                return commands
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) { close(.withoutTheKeyboard) }
}

final class SearchPanelWindow: KeyPanel {
    /// Room for the shadow
    static let shadow = Elevation.dialog.reach
    static let size = CGSize(width: SearchView.width + 2 * shadow, height: SearchView.greatestHeight + 2 * shadow)

    override init() {
        super.init()
        hasShadow = false // The view draws its own
    }

    /// In the middle, a fifth of the screen from its top, where the eyes are
    static func frame(on screen: Rect, mainMonitorHeight: CGFloat) -> CGRect {
        // Monitor rects have their origin in the top left corner of the main monitor, AppKit in the bottom left one
        let top = screen.minY + screen.height / 5 - shadow
        return CGRect(x: screen.minX + (screen.width - size.width) / 2, y: mainMonitorHeight - top - size.height, width: size.width, height: size.height)
    }
}

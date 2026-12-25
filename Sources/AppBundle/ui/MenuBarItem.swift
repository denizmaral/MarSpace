import AppKit
import Combine
import Common
import SwiftUI

/// The menu bar item of MarSpace and its panel: an `NSStatusItem` of its own, not SwiftUI's `MenuBarExtra`. On macOS 27
/// the menu bar shows replicas of the items: a click reaches the app only as the action of the item's button, made up
/// at the middle of the item. `MenuBarExtra` handles it inside and doesn't tell where the item was clicked, so a
/// workspace of the row couldn't be clicked (see ``MenuBarClicks``). Any other click opens the panel.
///
/// The item is drawn into an image (``MenuBarItemContent``) when what it shows changes, and once per frame while a change
/// is animated (``MenuBarAnimator``). The panel exists only while it's open
@MainActor
final class MenuBarItem: NSObject {
    static let shared = MenuBarItem()

    private var statusItem: NSStatusItem? = nil
    private var subscriptions: [AnyCancellable] = []
    private var appearanceObservation: NSKeyValueObservation? = nil
    private var isUpdateScheduled = false
    private var drawn: Drawn? = nil
    private var panel: PanelWindow? = nil
    /// Above the median of a debug build on a busy Mac (59 to 87 ms), see “Measured” in dev-docs/window-architecture.md
    private static let slowOpening: Duration = .milliseconds(100)
    /// A click on the item closes the open panel, which is told of it first: it loses the keyboard, or the click was beside it. Then the item is told
    /// of the same click, and doesn't open the panel again
    private var panelClosedAt: ContinuousClock.Instant? = nil
    /// Until the item is told. An estimate, not measured yet: see “Measured” in dev-docs/window-architecture.md
    private static let sameClick: Duration = .milliseconds(300)

    private override init() {}

    /// Before the accessibility permission is granted: the panel tells how to grant it
    func start() {
        if statusItem != nil { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = aeroSpaceAppName
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem = item
        let scheduleUpdate: (()) -> Void = { [weak self] _ in self?.scheduleUpdate() }
        subscriptions = [
            TrayMenuModel.shared.objectWillChange.sink(receiveValue: scheduleUpdate),
            MenuBarAnimator.shared.objectWillChange.sink(receiveValue: scheduleUpdate),
        ]
        afterEveryChange(of: { _ = (EngineState.shared.isEnabled, EngineState.shared.mayControlWindows, Desk.shared.picture, Health.needsTheUser()) }) { [weak self] in self?.update() }
        appearanceObservation = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.scheduleUpdate() }
        }
        update()
    }

    // MARK: - The item

    /// `objectWillChange` comes before the change: the item is drawn after it, once for all the changes of a session
    private func scheduleUpdate() {
        if isUpdateScheduled { return }
        isUpdateScheduled = true
        Task.startUnstructured { @MainActor in
            self.isUpdateScheduled = false
            self.update()
        }
    }

    private enum Drawn: Equatable {
        case item(MenuBarState, MenuBarTransition?, isDark: Bool)
        case symbol(String)
    }

    private func update() {
        guard let button = statusItem?.button else { return }
        let engine = EngineState.shared
        let drawn: Drawn
        switch (engine.mayControlWindows, engine.isEnabled) {
            case (true, true):
                let state = TrayMenuModel.shared.menuBarStateToDraw()
                MenuBarAnimator.shared.follow(state)
                drawn = .item(state, MenuBarAnimator.shared.transition, isDark: button.effectiveAppearance.isDark)
            case (true, false): drawn = .symbol("pause.circle.fill")
            case (_, _): drawn = .symbol("exclamationmark.triangle.fill")
        }
        if drawn == self.drawn { return }
        self.drawn = drawn
        switch drawn {
            case .item(let state, let transition, let isDark):
                let content = MenuBarItemContent(state: state, transition: transition, color: isDark ? .white : .black)
                if let cgImage = content.cgImage {
                    // Drawn at twice its size in points
                    button.image = NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / 2, height: CGFloat(cgImage.height) / 2))
                    button.title = ""
                } else {
                    button.image = nil
                    button.title = state.desk.text
                }
                button.setAccessibilityLabel(state.desk.text)
            case .symbol(let name):
                let image = NSImage(systemSymbolName: name, accessibilityDescription: aeroSpaceAppName)
                button.image = image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .regular))
                button.title = ""
                button.setAccessibilityLabel(aeroSpaceAppName)
        }
    }

    // MARK: - Clicks and the panel

    /// Not by a click: the user is told that MarSpace needs a permission. It doesn't depend on the item, see
    /// ``PanelFrame/topLeft(below:width:visibleFrame:)``
    func showPanel() {
        if panel == nil, let screen = NSScreen.screens.first { openPanel(below: nil, on: screen) } // The one with the menu bar
    }

    @objc private func clicked(_ button: NSStatusBarButton) {
        if EngineState.shared.isEnabled, let workspace = MenuBarClicks.clickedWorkspace(on: button) {
            return DeskAction.goToWorkspace(workspace).start()
        }
        if panel != nil {
            closePanel()
        } else if panelClosedAt.map({ .now - $0 > Self.sameClick }) ?? true {
            guard let window = unsafe button.window, let screen = window.screen ?? NSScreen.screens.first else { return }
            openPanel(below: window.frame, on: screen)
            button.highlight(true)
        }
    }

    /// - Parameter item: the frame of the menu bar item
    private func openPanel(below item: CGRect?, on screen: NSScreen) {
        let start = ContinuousClock.now
        let topLeft = PanelFrame.topLeft(below: item, width: PanelView.width, visibleFrame: screen.visibleFrame)
        let model = PanelModel(exits: PanelModel.Exits(
            // Not the next panel: a session that waits for an app ends seconds after the click
            close: { [weak self] in if self?.panel?.model === $0 { self?.closePanel($1) } },
            openWindow: { WindowController.shared.show(showsHealth: $0) },
            search: { SearchPanel.shared.toggle() },
            quit: {
                Task.startUnstructured {
                    runTerminationHandlerOnce()
                    terminateApp()
                }
            },
        ))
        let panel = PanelWindow(model, maxHeight: PanelFrame.maxHeight(top: topLeft.y, visibleFrame: screen.visibleFrame))
        self.panel = panel
        panel.open(at: topLeft)
        logOpening("panel", since: start, limit: Self.slowOpening)
    }

    func closePanel(_ closing: BorrowedKeyboard.Closing = .byTheUser) {
        guard let panel else { return }
        self.panel = nil // Released: nothing of it is kept while it's closed
        panelClosedAt = .now
        panel.end(closing)
        statusItem?.button?.highlight(false)
    }
}

extension NSAppearance {
    fileprivate var isDark: Bool { bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight]).map { $0 == .darkAqua || $0 == .vibrantDark } ?? false }
}

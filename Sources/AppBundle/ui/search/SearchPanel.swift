import AppKit
import Common
import SwiftUI

/// The search over all apps: opened from anywhere with the shortcut of the action, it goes to a window or a workspace. MarSpace doesn't
/// become the active app for it, so Escape leaves everything as it was. The panel exists only while it's open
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
    func toggle() {
        if model == nil { open() } else { close() }
    }

    private func open() {
        let start = ContinuousClock.now
        let model = SearchModel(.desk) { [weak self] target in self?.go(to: target) }
        self.model = model
        if isUnitTest { return }
        let window = makeWindow(for: model)
        window.makeKeyAndOrderFront(nil)
        self.window = window
        let duration = ContinuousClock.now - start
        let message = "search panel: ms=\(duration.milliseconds) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
        if duration > Self.slowOpening {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }

    private func makeWindow(for model: SearchModel) -> NSPanel {
        let screen = globalFocus.workspace.workspaceMonitorInfo.visibleRect
        let window = SearchPanelWindow()
        window.delegate = self
        // As large as the search can get: it's empty where nothing is drawn, a click there goes to what is under it
        window.contentView = NSHostingView(rootView: SearchView(model: model, prompt: "Windows and workspaces")
            .tint(Color(nsColor: .controlAccentColor))
            .frame(width: SearchPanelWindow.size.width, height: SearchPanelWindow.size.height, alignment: .top)
            .padding(.top, SearchPanelWindow.shadow)
            .onExitCommand { [weak self] in self?.close() })
        window.setFrame(SearchPanelWindow.frame(on: screen, mainMonitorHeight: mainMonitorInfo.height), display: false)
        return window
    }

    func close() {
        guard model != nil else { return }
        model = nil
        guard let window else { return }
        self.window = nil
        window.delegate = nil
        window.orderOut(nil)
        window.contentView = nil
        resetFocusFollowsMouse(because: "the search was closed") // The mouse may be over another window by now
    }

    private func go(to target: Search.Target) {
        close()
        switch target {
            case .window(let id): DeskAction.goToWindow(id).start()
            case .workspace(let name): DeskAction.goToWorkspace(name).start()
            case .setting, .shortcut, .rule: break // They aren't on the desk
        }
    }

    func windowDidResignKey(_ notification: Notification) { close() }
}

final class SearchPanelWindow: NSPanel {
    /// Room for the shadow
    static let shadow: CGFloat = 60
    static let size = CGSize(width: SearchView.width + 2 * shadow, height: 520)

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: true)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // The view draws its own
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }

    /// In the middle, a fifth of the screen from its top, where the eyes are
    static func frame(on screen: Rect, mainMonitorHeight: CGFloat) -> CGRect {
        // Monitor rects have their origin in the top left corner of the main monitor, AppKit in the bottom left one
        let height = size.height + shadow
        let top = screen.minY + screen.height / 5 - shadow
        return CGRect(x: screen.minX + (screen.width - size.width) / 2, y: mainMonitorHeight - top - height, width: size.width, height: height)
    }
}

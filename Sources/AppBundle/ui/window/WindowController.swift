import AppKit
import Common
import SwiftUI

/// Opens the window. MarSpace has a Dock icon while it's open (it can be found with cmd-tab), none otherwise.
///
/// The window and its views exist only while it's open: MarSpace runs all day, the window is opened once in a while (its views are most of
/// the memory of MarSpace)
@MainActor
final class WindowController: NSObject, NSWindowDelegate {
    static let shared = WindowController()

    private(set) var window: NSWindow? = nil
    private(set) var model: WindowModel? = nil
    private let store: SettingsStore
    private let defaults: UserDefaults
    /// The window that had the focus of MarSpace when this one got the keyboard. macOS goes back to it on its own when this one closes
    private var focusBefore: OpaqueWindowId? = nil
    /// The window opens where it was closed
    private static let lastPlace = "windowPlace"
    /// The settings window before this one took at least that long, this one half of it (`dev-docs/window-architecture.md`, "Measured")
    private static let slowOpening: Duration = .milliseconds(400)

    /// The size from which on everything has its room: a workspace from close by, or the keyboard, beside its column
    nonisolated static let smallest = CGSize(width: 1040, height: 700)

    init(store: SettingsStore = .shared, defaults: UserDefaults = .standard) {
        (self.store, self.defaults) = (store, defaults)
    }

    /// - Parameter showsHealth: with the list of what is wrong
    func show(showsHealth: Bool = false) {
        let start = ContinuousClock.now
        let window = window ?? makeWindow()
        // The Dock keeps the tile image of a bundle id: AeroSpace's (the same id) would come back. The icon of the bundle
        // goes to the Dock tile directly
        NSApp.applicationIconImage = Bundle.main.image(forResource: "AppIcon")
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if showsHealth { model?.showHealth() }
        let duration = ContinuousClock.now - start
        let message = "window opened: ms=\(duration.milliseconds) footprintMB=\(MemoryFootprint.megabytes ?? -1)"
        if duration > Self.slowOpening {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }

    @discardableResult
    func makeWindow() -> NSWindow {
        let model = WindowModel(store: store, place: defaults.string(forKey: Self.lastPlace).flatMap(WindowPlace.init) ?? .workspaces)
        self.model = model
        let window = KeyedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false,
        )
        window.press = { [weak model] in model?.press($0) ?? false }
        window.title = aeroSpaceAppName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbar = NSToolbar() // The buttons of the window stand in the middle of the bar
        window.toolbarStyle = .unified
        // The bar is where the title bar is. In a movable window a press there drags the window and never reaches a button; the empty part of
        // the bar drags it instead (see WindowBar). A window manager can move the window all the same
        window.isMovable = false
        let content = NSHostingView(rootView: WindowView().environment(model))
        content.sizingOptions = [] // The window has its own smallest size
        window.contentView = content
        window.contentMinSize = Self.smallest
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("MarSpaceWindow")
        store.undoManager = window.undoManager // ⌘Z, ⇧⌘Z and the Edit menu
        self.window = window
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) {
        focusBefore = globalFocus.windowOrNil?.windowId
    }

    func windowDidResignKey(_ notification: Notification) { model?.keyboard.loseTheKeyboard() }

    func windowWillClose(_ notification: Notification) {
        giveTheKeyboardBack(hasIt: window?.isKeyWindow == true)
        if let model {
            model.close()
            defaults.set(model.place.rawValue, forKey: Self.lastPlace)
        }
        NSApp.setActivationPolicy(.accessory)
        // Not in the middle of its closing
        Task.startUnstructured { @MainActor in self.releaseWindowIfClosed() } // The singleton
    }

    /// macOS gives it to the window that had it before. If another one got the focus of MarSpace meanwhile, e.g. since that one was dropped on
    /// another workspace, macOS would go there
    /// - Parameter hasIt: this window. Otherwise the user is somewhere else already
    /// - Parameter appBefore: the app that had the keyboard before MarSpace
    func giveTheKeyboardBack(hasIt: Bool, appBefore: @autoclosure () -> pid_t? = RunningApps.frontmostHistory.previousPid) {
        guard hasIt else { return }
        switch globalFocus.asLeaf {
            case .window(let focus): if focus.windowId != focusBefore { focus.nativeFocus() }
            // The user stays there: that macOS goes back to that app isn't their choice, and the next session takes the keyboard again
            case .emptyWorkspace: if let pid = appBefore() { macosFocus.macosIsTold(of: nil, of: pid) }
        }
    }

    private func releaseWindowIfClosed() {
        guard let window, !window.isVisible else { return } // Opened again meanwhile
        window.delegate = nil
        window.contentView = nil
        self.window = nil
        model = nil
        perfLogger.debug("window closed: footprintMB=\(MemoryFootprint.megabytes ?? -1)")
    }
}

/// Its keys come before the views: SwiftUI may keep keys that nothing handles
private final class KeyedWindow: NSWindow {
    /// - Returns: whether the key was for the window
    var press: @MainActor (WindowKey) -> Bool = { _ in false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let key = WindowKey(event), !isTyping(key), press(key) { return }
        super.sendEvent(event)
    }

    /// Escape also leaves a field, but the characters that an input method is composing first
    private func isTyping(_ key: WindowKey) -> Bool {
        guard let text = firstResponder as? NSTextView else { return false }
        return key != .escape || text.hasMarkedText()
    }
}

/// The keys that do something in the window wherever the focus is, as long as nothing is typed
enum WindowKey: Equatable {
    case escape, left, right, `return`
    /// What it types without a modifier key, in capitals like the names of the workspaces
    case character(String)

    init?(_ event: NSEvent) {
        self.init(RecordedKeys(keyCode: event.keyCode, event.modifierFlags), characters: event.charactersIgnoringModifiers)
    }

    /// nil: the key of a shortcut
    init?(_ keys: RecordedKeys, characters: String?) {
        switch keys {
            case .cancel: self = .escape
            case .chord(let chord) where chord.modifiers.isEmpty:
                switch chord.key {
                    case .leftArrow: self = .left
                    case .rightArrow: self = .right
                    case .return: self = .return
                    default: self = .character((characters ?? "").uppercased())
                }
            case .chord, .unknown: return nil
        }
    }
}

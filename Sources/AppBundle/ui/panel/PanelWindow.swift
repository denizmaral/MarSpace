import AppKit
import SwiftUI

/// The window of the panel. It takes the keyboard for ⌘Q, Escape and the keys of the workspaces. The tests have a subclass that can't take it
class PanelWindow: KeyPanel {
    let model: PanelModel
    /// What its screen has under the menu bar item (see ``PanelFrame``)
    let maxHeight: CGFloat
    private let keyboard: BorrowedKeyboard
    /// Listens for clicks beside the panel
    private var clicksBeside: Any? = nil

    init(_ model: PanelModel, maxHeight: CGFloat, keyboard: BorrowedKeyboard = .shared) {
        (self.model, self.maxHeight, self.keyboard) = (model, maxHeight, keyboard)
        super.init()
        hasShadow = true
        // The window follows the size of the content (its pages, a workspace that comes or goes)
        contentView = NSHostingView(rootView: Self.content(model, maxHeight: maxHeight).onGeometryChange(for: CGSize.self, of: \.size) { [weak self] in self?.resize(to: $0) })
    }

    /// The panel at its own size, whatever the size of the window
    static func content(_ model: PanelModel, maxHeight: CGFloat) -> some View {
        PanelView(maxHeight: maxHeight).environment(model).environmentObject(TrayMenuModel.shared).fixedSize()
    }

    func open(at topLeft: CGPoint) {
        if let contentView { resize(to: contentView.fittingSize, topLeft: topLeft) }
        keyboard.take(for: .panel)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        clicksBeside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let location = event.locationInWindow // It has no window: on the screen
            MainActor.assumeIsolated { self?.clickedBeside(onTheMenuBar: isMenuBar(at: location.withYAxisFlipped)) }
        }
    }

    /// The top left corner of the panel stays where it is, under the item. The content doesn't ask for more than the
    /// screen has under the item (see ``PanelView``): the window wouldn't follow it there either
    private func resize(to size: CGSize, topLeft: CGPoint? = nil) {
        guard size.width > 0, size.height > 0 else { return }
        setFrame(PanelFrame.frame(size: size, topLeft: topLeft ?? CGPoint(x: frame.minX, y: frame.maxY), maxHeight: maxHeight), display: true)
        invalidateShadow()
    }

    /// macOS tells it before or after the panel lost the keyboard, in any order
    /// - Parameter onTheMenuBar: it takes the keyboard from nobody, and the panel wouldn't notice it
    func clickedBeside(onTheMenuBar: Bool) {
        if !onTheMenuBar { keyboard.loseToAnApp() } // It gets the keyboard now, if it hasn't yet: nothing may undo the click
        model.userLeft(.byTheUser)
    }

    func end(_ closing: BorrowedKeyboard.Closing) {
        clicksBeside.map(NSEvent.removeMonitor)
        clicksBeside = nil
        model.end()
        keyboard.giveBack(from: .panel, closing)
        orderOut(nil)
    }

    /// Only macOS calls it: it takes the keyboard from the app in front
    override func becomeKey() {
        super.becomeKey()
        tookTheKeyboard()
    }

    /// Again after System Settings, if it has the steps to the permission
    func tookTheKeyboard() { keyboard.take(for: .panel) }

    override func resignKey() {
        super.resignKey()
        lostTheKeyboard()
    }

    func lostTheKeyboard() { model.userLeft(.withoutTheKeyboard) }

    /// Before the views: the panel has no text to type into, and SwiftUI may keep keys that nothing handles
    override func sendEvent(_ event: NSEvent) {
        if event.type != .keyDown || !press(event) { super.sendEvent(event) }
    }

    /// The key of a workspace goes there. With Option, the workspace is kept in the row of the menu bar item or not any more, if there is one
    /// - Returns: whether the key was for the panel
    private func press(_ event: NSEvent) -> Bool {
        let menuBar = TrayMenuModel.shared
        guard EngineState.shared.mayControlWindows, let key = WorkspaceKey(event),
              let workspace = menuBar.menuBarState.workspaces.first(where: { key.means($0.name) })
        else { return false }
        if !key.hasOption {
            model.goToWorkspace(workspace.name)
        } else if menuBar.experimentalUISettings.displayStyle.showsStrip {
            menuBar.toggleFavorite(workspace.name)
        }
        return true
    }

    /// Escape
    override func cancelOperation(_ sender: Any?) { model.stepBack() }
}

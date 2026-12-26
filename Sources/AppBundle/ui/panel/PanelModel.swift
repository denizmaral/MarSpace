import AppKit
import Observation

/// Where the user is in the panel, and what they hold in it. Lives as long as the panel is open, and with it the watch on the places of all windows
@MainActor
@Observable
final class PanelModel {
    enum Page { case workspaces, menuBar }

    /// Where one leaves the panel to. It's told by who opens it: the panel doesn't know the window
    struct Exits {
        let close: @MainActor (PanelModel, BorrowedKeyboard.Closing) -> Void
        let openWindow: @MainActor (_ showsHealth: Bool) -> Void
        let search: @MainActor () -> Void
        let quit: @MainActor () -> Void
    }

    private(set) var page: Page
    @ObservationIgnored let updates: UpdateController
    private let requests = DeskRequests()
    /// Why the last thing that was asked for didn't happen
    var refusal: String? { requests.refusal }
    /// Carries the windows from one workspace to another
    @ObservationIgnored let hand: Hand
    // periphery:ignore - Desk has it weakly
    @ObservationIgnored private let watch: DeskWatch
    @ObservationIgnored private let exits: Exits

    /// - Parameter page: the one that it opens with
    init(desk: Desk = .shared, updates: UpdateController = .shared, page: Page = .workspaces, exits: Exits) {
        self.page = page
        self.updates = updates
        self.exits = exits
        hand = Hand(desk: desk) { [requests] in try await requests.perform($0) }
        let screens = MapPlan(desk.picture, on: PanelView.stage).screens.values
        watch = desk.watch(.all, pixels: CGSize(
            width: (screens.map(\.width).max() ?? 0) * Self.pixelsPerPoint, height: (screens.map(\.height).max() ?? 0) * Self.pixelsPerPoint,
        ))
    }

    /// The most that a display of a Mac has
    private static let pixelsPerPoint: CGFloat = 2

    /// The panel stays if that isn't possible, and says why
    func goToWorkspace(_ name: String) {
        Task.startUnstructured { @MainActor in
            if try await self.requests.perform(.goToWorkspace(name)) == .done { self.close() }
        }
    }

    /// The panel closes after the next one opened, which gets the keyboard from it (``BorrowedKeyboard``)
    func openWindow(showsHealth: Bool = false) {
        exits.openWindow(showsHealth)
        close()
    }

    func search() {
        exits.search()
        close()
    }

    func quit() { exits.quit() }

    func toggleMenuBar() {
        Motion.surface.run { page = page == .menuBar ? .workspaces : .menuBar }
    }

    /// Escape: one step, whatever is open
    func stepBack() {
        if hand.held != nil {
            hand.putBack()
        } else if page == .menuBar {
            toggleMenuBar()
        } else {
            close()
        }
    }

    /// The panel lost the keyboard, or the mouse clicked beside it. Not while it has steps for the user to follow: System Settings, where they
    /// follow them, takes the keyboard and the clicks
    func userLeft(
        _ closing: BorrowedKeyboard.Closing, mayControlWindows: Bool = EngineState.shared.mayControlWindows,
        _ procedure: WindowControlPermission.Procedure = WindowControlPermission.shared.procedure,
    ) {
        if mayControlWindows || procedure.steps.isEmpty { exits.close(self, closing) }
    }

    private func close() { exits.close(self, .byTheUser) }

    /// The panel was closed, by whatever
    func end() {
        hand.letGo()
        TrayMenuModel.shared.previewMenuBarStyle(nil) // The mouse may still be over a style, it doesn't leave it
    }
}

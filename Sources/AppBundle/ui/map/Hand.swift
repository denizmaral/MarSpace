import Common
import Observation
import SwiftUI

/// A window that the mouse picked up on a picture of the desk, until it's at its new place
@MainActor
@Observable
final class HeldWindow {
    let window: WindowPicture
    /// The workspace that it comes from
    let source: String
    /// The workspace that gets it if it's dropped now
    fileprivate(set) var target: String
    /// What the drop does now. nil: the window goes back
    fileprivate(set) var action: DeskAction? = nil
    /// The desk when the window was picked up. The workspaces stay where they are on the map as long as it's held: one that would become
    /// empty, or isn't anymore, doesn't run away from the mouse
    let desk: DeskPicture
    fileprivate let origin: CGRect

    // Where it's drawn. Only its own view reads these: the map isn't drawn again for every step of the mouse
    fileprivate(set) var pointer: CGPoint
    /// From the pointer to the middle of the window
    fileprivate(set) var grip: CGSize
    fileprivate(set) var size: CGSize
    fileprivate(set) var isLanding = false

    fileprivate init(_ found: DeskSurface.Found, on desk: DeskPicture, at pointer: CGPoint) {
        (window, source, target, self.desk, self.pointer) = (found.window, found.workspace, found.workspace, desk, pointer)
        grip = CGSize(width: found.frame.midX - pointer.x, height: found.frame.midY - pointer.y)
        (size, origin) = (found.frame.size, found.frame)
    }
}

/// Carries a window to another workspace on a picture of the desk, or to another place on its own one: like a drag on the screen, it trades
/// places with the window under the mouse, and rearranges the layout once the mouse was held still (``HoldToRearrange``). The windows there
/// make room as they will when it's dropped (``Desk/pictureOfTheDrop``)
@MainActor
@Observable
final class Hand {
    private(set) var held: HeldWindow? = nil
    /// The mouse button is still down, but there is nothing to carry (anymore): no window was there, or Escape put it back
    @ObservationIgnored private var isEmptyUntilTheRelease = false
    /// What isn't over yet of a drop: the window flies to its place, and MarSpace moves the real one
    @ObservationIgnored private var unfinished: Set<Landing> = []
    @ObservationIgnored private var hold = HoldToRearrange()
    /// The map under the mouse at its last step
    @ObservationIgnored private var plan: MapPlan? = nil
    @ObservationIgnored private let desk: Desk
    @ObservationIgnored private let perform: @MainActor (DeskAction) async throws -> Void

    private enum Landing { case flies, moves }

    init(desk: Desk, perform: @escaping @MainActor (DeskAction) async throws -> Void) {
        (self.desk, self.perform) = (desk, perform)
    }

    /// A step of the mouse with the button down
    /// - Parameter plan: the map as it's drawn
    func drag(from start: CGPoint, to pointer: CGPoint, on plan: MapPlan) {
        if isEmptyUntilTheRelease { return }
        if let held {
            if held.isLanding { return } // The next one waits until this one is there
            self.plan = plan
            held.pointer = pointer
            aim(held, .now)
        } else if let found = surface(plan).window(at: start) {
            let held = HeldWindow(found, on: desk.picture, at: start)
            (self.held, self.plan, hold) = (held, plan, HoldToRearrange())
            // Small enough to see what is under it
            Motion.surface.run { (held.size, held.grip) = (Self.size(of: found.frame.size), .zero) }
            held.pointer = pointer
            aim(held, .now) // A quick hand is somewhere else with the first step
            follow(held)
        } else {
            isEmptyUntilTheRelease = true
        }
    }

    /// While the mouse is still, too: the drag begins to rearrange, and the desk under the mouse may change
    private func follow(_ held: HeldWindow) {
        Task.startUnstructured { @MainActor [weak self] in
            while let self, self.held === held, !held.isLanding {
                try await Task.sleep(for: HoldToRearrange.pollInterval)
                if !held.isLanding, self.held === held { self.aim(held, .now) }
            }
        }
    }

    /// Where the mouse is now, the window goes to this place
    func aim(_ held: HeldWindow, _ now: ContinuousClock.Instant) {
        hold.mouse(isAt: held.pointer, now)
        guard let place = plan?.place(at: held.pointer) else { return aim(held, at: held.source, nil) }
        // The desk as it is, not as it is drawn: there the window is under the mouse already
        aim(held, at: place.workspace, desk.action(dropping: held.window.id, on: place.workspace, at: place.part, isRearranging: hold.isRearranging))
    }

    private func aim(_ held: HeldWindow, at target: String, _ action: DeskAction?) {
        if target == held.target, action == held.action { return }
        Motion.surface.run {
            (held.target, held.action) = (target, action)
            if let action { desk.hold(for: action) } else { desk.letGo() }
        }
    }

    /// The desk as it's drawn
    private func surface(_ plan: MapPlan) -> DeskSurface { DeskSurface(picture: desk.pictureOfTheDrop ?? desk.picture, plan: plan) }

    /// The mouse button is up. The window goes to its place among the others. Over no workspace that is the old one
    func drop(on plan: MapPlan) {
        isEmptyUntilTheRelease = false
        guard let held, !held.isLanding else { return }
        self.plan = plan
        aim(held, .now)
        land(held, at: surface(plan).frame(of: held.window.id)) // A pinned one stays on the workspace that is shown, wherever it's dropped
    }

    /// Back to where it came from: Escape, or macOS took the mouse away
    func putBack() {
        guard let held, !held.isLanding else { return }
        aim(held, at: held.source, nil)
        land(held, at: held.origin)
        isEmptyUntilTheRelease = true
    }

    /// The gesture is over, whichever way
    func release() {
        putBack() // Unless it was dropped
        isEmptyUntilTheRelease = false
    }

    /// - Parameter place: nil: the window was closed meanwhile
    private func land(_ held: HeldWindow, at place: CGRect?) {
        held.isLanding = true
        unfinished = [.flies]
        if let action = held.action {
            unfinished.insert(.moves)
            Task.startUnstructured { @MainActor in
                defer { self.finished(.moves) }
                try await self.perform(action)
            }
        }
        Motion.settle.run {
            guard let place else { return }
            (held.pointer, held.grip, held.size) = (CGPoint(x: place.midX, y: place.midY), .zero, place.size)
        } completion: {
            self.finished(.flies)
        }
    }

    private func finished(_ part: Landing) {
        unfinished.remove(part)
        if held == nil || !unfinished.isEmpty { return }
        Motion.travel.run { letGo() } // A workspace that is empty now goes to the others at the foot of the map
    }

    /// Nothing is held anymore, at once: the map goes away
    func letGo() {
        held = nil
        desk.letGo()
    }

    private static func size(of tile: CGSize) -> CGSize {
        let scale = min(1, largest.width / tile.width, largest.height / tile.height)
        return CGSize(width: max(tile.width * scale, smallest.width), height: max(tile.height * scale, smallest.height))
    }

    private static let largest = CGSize(width: 130, height: 90)
    private static let smallest = CGSize(width: 44, height: 34)
}

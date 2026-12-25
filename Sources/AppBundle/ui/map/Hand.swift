import Common
import Observation
import SwiftUI

/// A window or a whole workspace that the mouse picked up on a picture of the desk, until it's at its new place
@MainActor
@Observable
final class HeldThing {
    let thing: DeskSurface.Thing
    /// The workspace that the window comes from, or the one that is held
    let source: String
    /// The workspace that gets the window if it's dropped now. A workspace that is held is its own
    fileprivate(set) var target: String
    /// What the drop does now. nil: it goes back
    fileprivate(set) var action: DeskAction? = nil
    /// The desk when it was picked up. The workspaces stay where they are on the map as long as it's held: one that would become
    /// empty, or isn't anymore, doesn't run away from the mouse
    let desk: DeskPicture
    fileprivate let origin: CGRect

    // Where it's drawn. Only its own view reads these: the map isn't drawn again for every step of the mouse
    fileprivate(set) var pointer: CGPoint
    /// From the pointer to its middle
    fileprivate(set) var grip: CGSize
    fileprivate(set) var size: CGSize
    fileprivate(set) var isLanding = false
    /// As it was drawn when it was dropped, until it's there. The desk has the drop earlier, and it can't be tried on that one: two windows that traded
    /// places would trade them back
    fileprivate var mapOfTheDrop: MapOfTheDrop? = nil

    fileprivate struct MapOfTheDrop {
        /// nil: it goes back
        let picture: DeskPicture?
        let plan: MapPlan
        /// See ``Hand/landingPlace``
        let place: String?
    }

    fileprivate init(_ found: DeskSurface.Found, on desk: DeskPicture, at pointer: CGPoint) {
        (thing, source, target, self.desk, self.pointer) = (found.thing, found.workspace, found.workspace, desk, pointer)
        grip = CGSize(width: found.frame.midX - pointer.x, height: found.frame.midY - pointer.y)
        (size, origin) = (found.frame.size, found.frame)
    }

    var window: WindowPicture? { if case .window(let window) = thing { window } else { nil } }
    var workspace: WorkspacePicture? { if case .workspace(let workspace) = thing { workspace } else { nil } }
}

/// Carries a window to another place on a picture of the desk, on its own workspace or on another one: the place under the mouse says at once
/// where it goes (``WindowDrop/at(_:onPictureOf:dragging:)``). The windows there make room as they will when it's dropped (``Desk/pictureOfTheDrop``).
///
/// Or a workspace to another monitor. It's shown there on the map while it's held over it, and the one that was shown steps back
@MainActor
@Observable
final class Hand {
    private(set) var held: HeldThing? = nil
    /// The mouse button is still down, but there is nothing to carry (anymore): nothing was there, or Escape put it back
    @ObservationIgnored private var isEmptyUntilTheRelease = false
    /// What isn't over yet of a drop: the window flies to its place, and MarSpace moves the real one
    @ObservationIgnored private var unfinished: Set<Landing> = []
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
            aim(held)
        } else if let found = surface(plan).thing(at: start) {
            let held = HeldThing(found, on: desk.picture, at: start)
            (self.held, self.plan) = (held, plan)
            // Small enough to see what is under it
            Motion.surface.run { (held.size, held.grip) = (plan.held.of(found.frame.size), .zero) }
            held.pointer = pointer
            aim(held) // A quick hand is somewhere else with the first step
            follow(held)
        } else {
            isEmptyUntilTheRelease = true
        }
    }

    /// No event comes while the mouse is still, but the desk under it may change: a window is closed, and the other ones move
    private func follow(_ held: HeldThing) {
        Task.startUnstructured { @MainActor [weak self, desk] in
            for await _ in Observations({ desk.picture }) {
                guard let self, self.held === held, !held.isLanding else { return }
                aim(held)
            }
        }
    }

    /// Where the mouse is now, it goes to this place
    private func aim(_ held: HeldThing) {
        switch held.thing {
            case .window(let window):
                guard let place = plan?.place(at: held.pointer) else { return aim(held, at: held.source, nil) }
                // The desk as it is, not as it is drawn: there the window is under the mouse already
                aim(held, at: place.workspace, desk.action(dropping: window.id, on: place.workspace, at: place.part))
            case .workspace(let workspace):
                aim(held, at: workspace.name, plan?.monitor(at: held.pointer).flatMap { desk.picture.drop(of: workspace.name, onMonitor: $0) })
        }
    }

    private func aim(_ held: HeldThing, at target: String, _ action: DeskAction?) {
        if target == held.target, action == held.action { return }
        Motion.surface.run {
            (held.target, held.action) = (target, action)
            if let action { desk.hold(for: action) } else { desk.letGo() }
        }
    }

    /// The desk with what this hand holds at its new place. Another one may hold something on another map: that one is drawn there.
    /// A workspace that goes away with its last window is still there, empty: the window can go back
    var pictureOfTheDrop: DeskPicture? {
        if let map = held?.mapOfTheDrop { return map.picture }
        guard let held, var picture = desk.pictureOfTheDrop else { return nil }
        if held.window != nil, !picture.workspaces.contains(where: { $0.name == held.source }),
           let source = held.desk.workspaces.first(where: { $0.name == held.source })
        {
            picture.workspaces.append(WorkspacePicture(name: source.name, monitorIndex: source.monitorIndex, isEffectivelyEmpty: true, layout: source.layout))
        }
        return picture
    }

    /// The map with what is held at its new place. For a window it's the same map: the windows make room on it. For a workspace the others do, and
    /// the monitor under the mouse stays there
    /// - Parameter plan: of the desk when it was picked up. What the mouse means is always decided on that one
    func planOfTheDrop(_ plan: MapPlan) -> MapPlan {
        guard let held, held.workspace != nil else { return plan }
        if let map = held.mapOfTheDrop { return map.plan }
        guard case .moveWorkspace(_, let monitor) = held.action, let pictureOfTheDrop else { return plan }
        return plan.rearranged(for: pictureOfTheDrop, keeping: monitor)
    }

    /// What is held goes to this workspace, or is this one and goes to another monitor. nil: it goes back
    var landingPlace: String? {
        if let map = held?.mapOfTheDrop { return map.place }
        guard let held, pictureOfTheDrop != nil else { return nil }
        return held.workspace != nil || held.target != held.source ? held.target : nil
    }

    /// The desk as it's drawn
    private func surface(_ plan: MapPlan) -> DeskSurface { DeskSurface(picture: pictureOfTheDrop ?? desk.picture, plan: plan) }

    /// The mouse button is up. What is held goes to its place among the others, or back over nothing
    func drop(on plan: MapPlan) {
        isEmptyUntilTheRelease = false
        guard let held, !held.isLanding else { return }
        self.plan = plan
        aim(held)
        let map = HeldThing.MapOfTheDrop(picture: pictureOfTheDrop, plan: planOfTheDrop(plan), place: landingPlace)
        held.mapOfTheDrop = map
        desk.letGo()
        switch held.thing {
            case .window(let window): land(held, at: surface(plan).frame(of: window.id)) // A pinned one stays on the workspace that is shown, wherever it's dropped
            case .workspace: land(held, at: map.plan.screens[held.target])
        }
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

    /// - Parameter place: nil: the window was closed meanwhile, or the workspace is gone
    private func land(_ held: HeldThing, at place: CGRect?) {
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
        guard let held else { return } // What another hand holds stays there
        self.held = nil
        if !held.isLanding { desk.letGo() } // It has already, otherwise
    }
}

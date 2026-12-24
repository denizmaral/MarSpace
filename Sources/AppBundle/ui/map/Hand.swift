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

/// Carries a window to another workspace on a picture of the desk. The windows there make room as they will when it's dropped
/// (``Desk/pictureOfTheDrop``)
@MainActor
@Observable
final class Hand {
    private(set) var held: HeldWindow? = nil
    /// The mouse button is still down, but there is nothing to carry (anymore): no window was there, or Escape put it back
    @ObservationIgnored private var isEmptyUntilTheRelease = false
    /// What isn't over yet of a drop: the window flies to its place, and MarSpace moves the real one
    @ObservationIgnored private var unfinished: Set<Landing> = []
    @ObservationIgnored private let desk: Desk
    @ObservationIgnored private let perform: @MainActor (DeskAction) async throws -> Void

    private enum Landing { case flies, moves }

    init(desk: Desk, perform: @escaping @MainActor (DeskAction) async throws -> Void) {
        (self.desk, self.perform) = (desk, perform)
    }

    /// A step of the mouse with the button down
    func drag(from start: CGPoint, to pointer: CGPoint, on surface: DeskSurface) {
        if isEmptyUntilTheRelease { return }
        if let held {
            if held.isLanding { return } // The next one waits until this one is there
            held.pointer = pointer
            aim(held, at: surface.plan.workspace(at: pointer))
        } else if let found = surface.window(at: start) {
            let held = HeldWindow(found, on: surface.picture, at: start)
            self.held = held
            // Small enough to see what is under it
            Motion.surface.run { (held.size, held.grip) = (Self.size(of: found.frame.size), .zero) }
            held.pointer = pointer
        } else {
            isEmptyUntilTheRelease = true
        }
    }

    /// - Parameter workspace: nil: over none, it would go back
    private func aim(_ held: HeldWindow, at workspace: String?) {
        let target = workspace ?? held.source
        if target == held.target { return }
        Motion.surface.run {
            held.target = target
            if target == held.source { desk.letGo() } else { desk.hold(held.window.id, over: target) }
        }
    }

    /// The mouse button is up. The window goes to its place among the others. Over no workspace that is the old one
    func drop(on surface: DeskSurface) {
        isEmptyUntilTheRelease = false
        guard let held, !held.isLanding else { return }
        land(held, at: surface.frame(of: held.window.id)) // A pinned one stays on the workspace that is shown, wherever it's dropped
    }

    /// Back to where it came from: Escape, or macOS took the mouse away
    func putBack() {
        guard let held, !held.isLanding else { return }
        aim(held, at: nil)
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
        if held.target != held.source {
            unfinished.insert(.moves)
            Task.startUnstructured { @MainActor in
                defer { self.finished(.moves) }
                try await self.perform(.moveWindow(held.window.id, toWorkspace: held.target))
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

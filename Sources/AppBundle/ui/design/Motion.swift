import AppKit
import Common
import SwiftUI

/// How things move, all of them: from where they come from, and they leave faster than they came
enum Motion {
    /// A press, a hover
    case press
    /// Something small appears or changes: a marker, a menu, a tile that makes room
    case surface
    /// Coming closer
    case travel
    /// One step back
    case back
    /// It's done: a little past its end
    case settle
    case leave

    var animation: Animation {
        switch self {
            case .press, .surface: .timingCurve(0.22, 1, 0.36, 1, duration: duration)
            case .travel: .timingCurve(0.3, 0.9, 0.25, 1, duration: duration)
            case .back: .timingCurve(0.35, 0.2, 0.15, 1, duration: duration)
            case .settle: .timingCurve(0.34, 1.4, 0.64, 1, duration: duration)
            case .leave: .timingCurve(0.4, 0, 1, 1, duration: duration)
        }
    }

    /// Seconds
    private var duration: Double {
        switch self {
            case .press: 0.16
            case .surface: 0.28
            case .travel: 0.52
            case .back: 0.38
            case .settle: 0.36
            case .leave: 0.14
        }
    }

    // What comes after something else

    /// The camera is nearly there: with the curve of ``travel`` nine tenths of its way take four tenths of the time
    static let delayUntilNearlyThere = travel.duration * 0.4
    /// Light goes over the drawn keyboard: the key that is farthest away, 15 keys, has it after a fifth of a second
    static func delay(ofKeysAway distance: Double) -> Double { distance * 0.013 }
    /// The rows of a list one after the other. A short list: ten of them take half a second
    static func delay(ofRow index: Int) -> Double { Double(index) * 0.05 }
    /// Long enough to see how it is before something comes to it
    static let look: Duration = .milliseconds(180)

    /// The one place that knows Reduce Motion: with it every change is there at once
    @MainActor
    var allowed: Animation? { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation }

    /// The change moves
    @MainActor
    func run(_ change: () -> Void, completion: @escaping () -> Void = {}) {
        let animation = allowed
        let watch = movesTheCamera && animation != nil && !isUnitTest ? FrameWatch("\(self)", on: NSApp.keyWindow?.screen) : nil
        withAnimation(animation, change) {
            watch?.end()
            completion()
        }
    }

    /// Everything on the map moves: its frames are measured
    private var movesTheCamera: Bool {
        switch self {
            case .travel, .back: true
            case .press, .surface, .settle, .leave: false
        }
    }
}

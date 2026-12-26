import Foundation

/// The part of the way that a movement has gone after a part of its time, both from 0 to 1
extension Double {
    /// Fast and then slower
    var easedOut: Double { 1 - pow(1 - self, 3) }
    /// Slow at both ends
    var easedInOut: Double { self < 0.5 ? 4 * self * self * self : 1 - pow(-2 * self + 2, 3) / 2 }
}

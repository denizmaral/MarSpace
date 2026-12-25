import CoreGraphics

/// A frame that MarSpace gives a floating window. An app decides the size of its window (see ``SizeFit``): whatever it makes of this one, the window
/// is around the same middle
struct FloatingFrame: Sendable, Equatable {
    private let size: CGSize
    private let middle: CGPoint
    /// The window isn't moved out of them: its screen, and what it covered beyond it already
    private let bounds: Rect

    init(_ rect: Rect, on screen: Rect) { self.init(rect, resizedTo: rect.size, on: screen) }

    /// - Parameter rect: where the window is
    init(_ rect: Rect, resizedTo size: CGSize, on screen: Rect) {
        self.size = size
        middle = rect.center
        bounds = screen.union(rect)
    }

    /// If the app takes the size
    var rect: Rect { rect(for: size) }

    /// - Parameter size: what the app made of it
    func rect(for size: CGSize) -> Rect {
        Rect(topLeftX: middle.x - size.width / 2, topLeftY: middle.y - size.height / 2, width: size.width, height: size.height).moved(into: bounds)
    }

    /// Gives it to the window, on the thread of its app. The size comes first: a window that refuses to be smaller isn't moved to and fro at every
    /// press.
    ///
    /// What macOS answers tells little, so the window is placed by the frame that it has then. Measured on macOS 27.2 with AppKit windows: one at
    /// the right or the bottom edge of the screen answers success and doesn't grow in that direction, and takes the size once it was moved. One that
    /// can't be resized (many dialogs) answers failure even for the size that it has, and can be moved
    /// - Parameter resize: asks for a size. false: macOS says that it failed
    /// - Parameter frame: where the window is now. nil: its app doesn't answer
    /// - Parameter move: puts the top left corner there. false: it failed
    /// - Returns: how many times the window was asked for the size. nil: its app doesn't answer, or the window can't be moved
    func apply(resize: (CGSize) throws -> Bool, frame: () throws -> Rect?, move: (CGPoint) throws -> Bool) rethrows -> Int? {
        var asks = 0
        func ask() throws -> Rect? {
            asks += 1
            _ = try resize(size)
            return try frame()
        }
        guard var now = try ask() else { return nil }
        if hasNoRoom(now) {
            guard try move(rect.topLeftCorner), let there = try ask() else { return nil }
            now = there
        }
        return try move(rect(for: now.size).topLeftCorner) ? asks : nil
    }

    /// The window stayed smaller than it was asked, and the size reaches beyond the bounds from there. One that stays smaller elsewhere has a maximum
    private func hasNoRoom(_ now: Rect) -> Bool {
        guard size.width - now.width > SizeFit.tolerance || size.height - now.height > SizeFit.tolerance else { return false }
        let asked = Rect(topLeftX: now.minX, topLeftY: now.minY, width: size.width, height: size.height)
        return asked.moved(into: bounds) != asked
    }
}

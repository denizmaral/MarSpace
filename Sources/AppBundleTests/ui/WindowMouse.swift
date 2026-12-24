import AppKit
import SwiftUI
import Testing

/// Uses a window through its events, as the mouse does: a view that lies over another one takes its clicks here too
@MainActor
struct WindowMouse {
    private let window: NSWindow
    private let height: CGFloat
    private static let steps = 10

    /// The window is there, but nobody sees it: one that isn't on the screen gets no events
    init(_ window: NSWindow) async throws {
        window.alphaValue = 0
        window.orderBack(nil)
        window.layoutIfNeeded()
        self.window = window
        height = try #require(window.contentView).bounds.height
        try await Task.sleep(for: .milliseconds(100)) // SwiftUI has drawn it
    }

    /// - Parameter point: from the top left corner
    private func send(_ type: NSEvent.EventType, _ point: CGPoint) async throws {
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: CGPoint(x: point.x, y: height - point.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1,
        )))
        try await Task.sleep(for: .milliseconds(10))
    }

    func click(_ point: CGPoint) async throws {
        try await send(.leftMouseDown, point)
        try await release(at: point)
    }

    /// The button stays down
    func drag(from start: CGPoint, to end: CGPoint) async throws {
        try await send(.leftMouseDown, start)
        for step in 1 ... Self.steps {
            let part = CGFloat(step) / CGFloat(Self.steps)
            try await send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
    }

    func release(at point: CGPoint) async throws { try await send(.leftMouseUp, point) }
}

/// The first click in a window that isn't in front does something, like in the window of MarSpace
final class FirstMouseHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

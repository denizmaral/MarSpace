import AppKit
import HotKey
import SwiftUI
import Testing

/// Uses a window through its events, as the mouse does: a view that lies over another one takes its clicks here too
@MainActor
struct WindowMouse {
    private let window: NSWindow
    private let height: CGFloat
    private static let steps = 10

    /// The window is there, but nobody sees it, and the real mouse doesn't find it: one that isn't on the screen gets no events. A menu can't be
    /// opened here: it would be on the screen of whoever works at the Mac, and take their keyboard
    ///
    /// A panel that doesn't activate its app takes the keyboard of the app in front with the first click, also when nobody sees it: here it must not
    /// be able to become key
    init(_ window: NSWindow) async throws {
        try #require(!window.styleMask.contains(.nonactivatingPanel) || !window.canBecomeKey, "it would take the keyboard of whoever works at this Mac")
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        window.layoutIfNeeded()
        // What VoiceOver does: SwiftUI makes the elements that ``frame(of:)`` looks for only then. It's no public API of AppKit
        _ = unsafe NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface" as NSString)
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

    /// The element with the name, as VoiceOver finds it: where it's drawn, without the numbers of the layout
    /// - Parameter label: what its name begins with
    /// - Returns: from the top left corner
    func frame(of label: String) throws -> CGRect {
        func find(_ element: NSObject) -> CGRect? {
            // A menu has it as its title, a text that is only read as its value
            let names = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].lazy.map(element.accessibilityFact)
            if names.contains(where: { ($0 as? String ?? ($0 as? NSAttributedString)?.string)?.hasPrefix(label) == true }) {
                return (element.accessibilityFact("accessibilityFrame") as? NSValue)?.rectValue
            }
            return (element.accessibilityFact("accessibilityChildren") as? [NSObject])?.lazy.compactMap(find).first
        }
        let onScreen = try #require(window.contentView.flatMap(find), "nothing is called \(label)")
        let frame = window.convertFromScreen(onScreen)
        return CGRect(x: frame.minX, y: height - frame.maxY, width: frame.width, height: frame.height)
    }

    func middle(of label: String) throws -> CGPoint {
        let frame = try frame(of: label)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func click(_ point: CGPoint) async throws {
        try await send(.leftMouseDown, point)
        try await release(at: point)
    }

    func press(_ key: Key, _ modifiers: NSEvent.ModifierFlags) throws { try pressKey(key, modifiers, in: window) }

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

extension NSObject {
    /// The elements of SwiftUI have these properties, but don't say that they are an `NSAccessibilityProtocol`
    fileprivate func accessibilityFact(_ key: String) -> Any? {
        responds(to: NSSelectorFromString(key)) ? value(forKey: key) : nil
    }
}

/// Through the app, as the keyboard does it: what listens to the keys of the app gets it too
/// - Parameter window: nil: the key is for none
@MainActor
func pressKey(_ key: Key, _ modifiers: NSEvent.ModifierFlags, in window: NSWindow? = nil) throws {
    NSApplication.shared.sendEvent(try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0,
        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(key.carbonKeyCode),
    )))
}

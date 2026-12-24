import SwiftUI

extension View {
    /// Like `onHover`, but whichever app is active. `onHover` waits until this one is, and the panel can be open before macOS
    /// lets it have the focus
    func onPointer(_ action: @escaping (_ isInside: Bool) -> Void) -> some View {
        background { PointerArea(action: action) }
    }
}

private struct PointerArea: NSViewRepresentable {
    let action: (Bool) -> Void

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ area: Area, context: Context) { area.action = action }

    final class Area: NSView {
        var action: ((Bool) -> Void)? = nil

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not made from a file") }

        /// It only watches. AppKit gave it the clicks and the drags of what it's behind, also where SwiftUI draws over it
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func mouseEntered(with event: NSEvent) { action?(true) }
        override func mouseExited(with event: NSEvent) { action?(false) }
    }
}

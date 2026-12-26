@testable import AppBundle
import AppKit
import Common
import SwiftUI

/// Draws the real views without the screen: nothing is ever seen on the Mac that it runs on, and nothing of its screen is in a picture
@MainActor
enum Offscreen {
    /// Pixels per point: that of the display that the views are drawn for
    nonisolated static let scale: CGFloat = 2
    /// Of a window with a title bar in macOS 27, measured in a picture of the screen
    private static let cornerOfWindows: CGFloat = 16

    /// - Parameter window: never ordered in. With its buttons, if it has some
    static func image(of window: NSWindow) throws -> CGImage {
        // The frame view has the content and the buttons
        let view = unsafe try (window.contentView?.superview).orThrow("the window has no content")
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush() // SwiftUI hands its layers over with the transaction
        let size = view.bounds.size
        let context = try Canvas(size).context
        context.scaleBy(x: scale, y: scale)
        if window.styleMask.contains(.titled) { // The window server rounds it
            context.addPath(RoundedRectangle(cornerRadius: cornerOfWindows, style: .continuous).path(in: view.bounds).cgPath)
            context.clip()
        }
        try view.layer.orThrow("the window has no layers").render(in: context)
        return try context.makeImage().orThrow("no image")
    }

    /// - Parameter size: nil: as large as it wants to be
    /// - Parameter settle: until what comes later is there, e.g. the titles of the windows
    static func image(of view: some View, size: CGSize? = nil, _ scheme: ColorScheme, settle: Duration = .milliseconds(50)) async throws -> CGImage {
        let window = Self.window(of: view, size: size, scheme)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: settle)
        return try image(of: window)
    }

    /// What comes later is there: the titles of the windows, which the apps are asked for, and what moves
    static func settle(_ window: NSWindow) async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
    }

    static func window(of view: some View, size: CGSize? = nil, _ scheme: ColorScheme) -> NSWindow {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
        host.sizingOptions = [] // The window doesn't follow it
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        return window
    }

    /// Where a picture is drawn, in the colors of the web
    struct Canvas {
        let context: CGContext

        init(_ size: CGSize) throws {
            let sRGB = try CGColorSpace(name: CGColorSpace.sRGB).orThrow("no sRGB")
            context = try unsafe CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue,
            ).orThrow("no bitmap")
        }
    }
}

extension CGImage {
    func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:]).orThrow("no PNG").write(to: file)
    }
}

extension Optional {
    fileprivate func orThrow(_ message: String) throws -> Wrapped {
        guard let self else { throw OffscreenError(description: message) }
        return self
    }
}

private struct OffscreenError: Error, CustomStringConvertible { let description: String }

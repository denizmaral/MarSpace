import AppKit
import Common

/// The icons of the apps in the workspace tiles and in the menu bar item. The body of the tiles is evaluated on every
/// update of the tray model, the icon lookup (file system, IconServices) runs once per app. The system icon is lazy and
/// multi resolution: only the representation for the size that it's drawn at is ever rendered
@MainActor
enum AppIconCache {
    static let size: CGFloat = 14
    private static var icons: [URL: NSImage] = [:]
    private static var bitmaps: [BitmapKey: CGImage] = [:]

    // periphery:ignore - the properties are only hashed
    private struct BitmapKey: Hashable {
        let url: URL
        let side: Int
    }

    static func setIconForTest(_ icon: NSImage, of url: URL) {
        check(isUnitTest)
        icons[url] = icon
        bitmaps = bitmaps.filter { $0.key.url != url }
    }

    static func icon(_ url: URL) -> NSImage {
        if let icon = icons[url] { return icon }
        if icons.count >= 64 { icons.removeAll() } // Apps that were used once. Rebuilding is cheap
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: size, height: size)
        icons[url] = icon
        return icon
    }

    /// The icon for the menu bar item, `side` pixels wide, in the standard dynamic range: the renderer of the item drew
    /// it all in an HDR color space for an HDR icon (macOS 26), in which its transparent parts came out black. Drawn once
    /// per app and size, the frames of an animation only copy it
    static func bitmap(_ url: URL, side: Int) -> CGImage? {
        let key = BitmapKey(url: url, side: side)
        if let bitmap = bitmaps[key] { return bitmap }
        if bitmaps.count >= 64 { bitmaps.removeAll() }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = unsafe CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        icon(url).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        let bitmap = context.makeImage()
        bitmaps[key] = bitmap
        return bitmap
    }
}

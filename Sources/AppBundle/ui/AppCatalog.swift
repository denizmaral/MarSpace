import AppKit

/// Names and icons of apps. Asking Launch Services is slow and an app icon holds all its sizes (up to 1024 px): each icon
/// is drawn once into a small bitmap, names and icons are cached, the running apps are listed at most every 2 seconds
@MainActor
enum AppCatalog {
    struct App {
        let bundleId: String
        let name: String
        let icon: NSImage
    }

    /// nil: not installed
    private static var names: [String: String?] = [:]
    private static var icons: [String: NSImage] = [:]
    private static var running: (date: Date, apps: [App])? = nil

    /// The bundle id if the app isn't installed (e.g. a window rule that came with the config of another Mac)
    static func name(of bundleId: String) -> String {
        installedName(of: bundleId) ?? bundleId
    }

    static func isInstalled(_ bundleId: String) -> Bool {
        installedName(of: bundleId) != nil
    }

    private static func installedName(of bundleId: String) -> String? {
        if let name = names[bundleId] { return name }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
            .map { FileManager.default.displayName(atPath: $0.path).replacing(".app", with: "") }
        names[bundleId] = name
        return name
    }

    static func icon(of bundleId: String) -> NSImage {
        if let icon = icons[bundleId] { return icon }
        let source = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId).map { NSWorkspace.shared.icon(forFile: $0.path) }
        let icon = thumbnail(source ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage())
        icons[bundleId] = icon
        return icon
    }

    static var runningApps: [App] {
        if let running, running.date.timeIntervalSinceNow > -2 { return running.apps }
        let apps = RunningApps.regular
            .compactMap { app -> App? in
                guard let bundleId = app.bundleId else { return nil }
                return App(bundleId: bundleId, name: app.nsApp.localizedName ?? name(of: bundleId), icon: icon(of: bundleId))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        running = (Date(), apps)
        return apps
    }

    /// 16 pt (32 px for Retina): the only size shown
    private static func thumbnail(_ image: NSImage) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        return NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            return true
        }
    }
}

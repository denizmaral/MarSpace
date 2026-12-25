import AppKit
import Common

/// A window as the window server knows it: where it's drawn, whatever its app says. No accessibility calls
struct WindowOnTheScreen: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    /// Top left origin
    let bounds: CGRect

    /// The menu bar, the Dock and menus are in others
    var isInTheNormalLayer: Bool { layer == 0 }

    /// Front to back
    nonisolated static func all(_ options: CGWindowListOption) -> [Self] {
        let start = ContinuousClock.now
        let infos = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = infos.compactMap(Self.init)
        let duration = ContinuousClock.now - start
        let message = "windows of the window server: ms=\(duration.milliseconds) windows=\(windows.count)"
        if duration > budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
        return windows
    }

    /// The ones that the user sees, without the ones of MarSpace (the focus border). Front to back
    nonisolated static func ofOtherApps() -> [Self] { all([.optionOnScreenOnly, .excludeDesktopElements]).filter { $0.pid != myPid } }

    /// On the main thread: a frame of a display with 60 Hz. Measured with 140 windows: 1.5 ms, 33 ms for the first call of a process
    nonisolated private static let budget: Duration = .milliseconds(16)
}

extension WindowOnTheScreen {
    private init?(_ info: [String: Any]) {
        guard let id = info[kCGWindowNumber as String] as? CGWindowID,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let layer = info[kCGWindowLayer as String] as? Int,
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
        else { return nil }
        self.init(id: id, pid: pid, layer: layer, bounds: bounds)
    }
}

extension [WindowOnTheScreen] {
    nonisolated func at(_ location: CGPoint) -> Self { filter { $0.bounds.contains(location) } }

    /// The front most one in the normal layer
    nonisolated var topmost: WindowOnTheScreen? { first(where: \.isInTheNormalLayer) }

    /// The menu bar is in front, no menu that is open: a click takes the keyboard from nobody. The items in it have no window of their own (macOS 27),
    /// so a click on the item of another app counts too, although what it opens may take the keyboard
    nonisolated var isMenuBarInFront: Bool { first?.layer == Int(CGWindowLevelForKey(.mainMenuWindow)) }
}

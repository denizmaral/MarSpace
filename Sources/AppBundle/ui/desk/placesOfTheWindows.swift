import AppKit
import Common

extension Workspace {
    /// The windows of ``windowsOfThePanel`` in the order in which they cover each other, the one in front first, as far as
    /// MarSpace knows it (the window server isn't asked): the last used one, then the floating ones, then the tiles
    @MainActor
    var windowsFrontToBack: [Window] {
        let shown = Set(windowsOfThePanel)
        let recent = windowsMostRecentFirst.filter(shown.contains)
        let others = recent.dropFirst()
        return recent.prefix(1) + others.filter(\.isFloating) + others.filter { !$0.isFloating }
    }

    /// Where the windows of the workspace are on its screen, or will be when it's shown, for a picture of it: in parts of the
    /// part of the screen without the menu bar and the Dock, rounded to the pixels of the picture. A column of a scrolling
    /// workspace that is off the screen is beyond its edge.
    ///
    /// They are those of ``windowsOfThePanel``. Without a place: a floating window that no session has seen on the screen yet.
    /// The places come from the layout, which is tried (see `tryOut`): nothing changes, no app is asked
    /// - Parameter gaps: nil: those of the engine
    @MainActor
    func placesOfTheWindows(pixels: CGSize, gaps: Gaps? = nil) -> [OpaqueWindowId: CGRect] {
        let windows = windowsOfThePanel
        if windows.isEmpty { return [:] }
        let screen = workspaceMonitorInfo.visibleRect
        return tryOut([self], gaps: gaps) {
            let tiles = tilesOfThePicture()
            return windows.reduce(into: [:]) { places, window in
                let rect: Rect? = switch window.windowParentCases {
                    case .tilingContainer: tiles[window]
                    case .floatingWindowsContainer: window.floatingFrameWhenShown
                    case .macosFullscreenWindowsContainer: screen
                    case .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer, .macosPopupWindowsContainer, nil: nil
                }
                places[window.windowId] = rect.map { $0.inParts(of: screen, pixels: pixels) }
            }
        }
    }

    /// Where a window goes if it's dropped on a picture of the workspace, from there or from another one (see ``WindowDrop``). The workspace doesn't
    /// have to be shown: its layout is tried
    /// - Parameter part: in parts of the screen, like ``placesOfTheWindows(pixels:gaps:)``. Beside the screen, the nearest place on it is meant
    /// - Returns: nil: it's over its own place, or there are no tiles for it: it floats, or the workspace does, or a window
    ///   in the fullscreen of MarSpace covers them
    @MainActor
    func drop(of window: Window, at part: CGPoint) -> WindowDrop? {
        let screen = workspaceMonitorInfo.visibleRect
        guard let point = CGPoint(x: screen.minX + part.x * screen.width, y: screen.minY + part.y * screen.height).coerce(in: screen) else { return nil }
        let drop = tryOut([self]) {
            _ = tilesOfThePicture()
            return WindowDrop.at(point, onPictureOf: self, dragging: window)
        }
        return drop?.canApply(to: window) == true ? drop : nil
    }

    /// Only within a `tryOut`
    @MainActor
    private func tilesOfThePicture() -> [Window: Rect] {
        takeWindowsOfHiddenSpacesAsThere()
        return tilesOnTheStrip()
    }

    /// Only within a `tryOut`. The layout leaves out the windows that are on a macOS Space that isn't shown, and the containers
    /// that had no other ones in the last normalization. The user has them all, and sees them when the Space is shown again
    @MainActor
    private func takeWindowsOfHiddenSpacesAsThere() {
        let hidden = allLeafWindowsRecursive.filter { $0.lifeStatus == .onHiddenSpace }
        if hidden.isEmpty { return }
        for window in hidden { window.lifeStatus = .alive }
        normalizeContainers()
    }
}

extension Rect {
    /// - Parameter pixels: of the whole picture. A change that is smaller than one of them is no change of the picture
    fileprivate func inParts(of screen: Rect, pixels: CGSize) -> CGRect {
        func part(_ value: CGFloat, _ length: CGFloat, _ pixels: CGFloat) -> CGFloat {
            length > 0 && pixels > 0 ? (value / length * pixels).rounded() / pixels : 0
        }
        let (left, right) = (part(minX - screen.minX, screen.width, pixels.width), part(maxX - screen.minX, screen.width, pixels.width))
        let (top, bottom) = (part(minY - screen.minY, screen.height, pixels.height), part(maxY - screen.minY, screen.height, pixels.height))
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

import AppKit
import Common
import SwiftUI

/// A workspace as it is, small: its windows where they are on its screen, for the tiles of the panel. The places of the
/// tiling windows come from the layout (``Workspace/tilesForPicture()``), with the gaps that the user configured
struct WorkspaceMiniature: Equatable {
    /// A window that is on the screen of the workspace, at least a part of it
    struct Pane: Equatable {
        let windowId: OpaqueWindowId
        let appBundleUrl: URL?
        /// In parts of the width and the height of the screen. It can reach beyond the screen
        let rect: CGRect
    }

    let layout: WorkspaceLayout
    /// From the back to the front
    let panes: [Pane]
    /// The windows on the strip of a scrolling workspace before and after the part that the screen shows
    let windowsBefore: Int
    let windowsAfter: Int
    /// The width of the screen by its height
    let aspectRatio: CGFloat

    /// The places are rounded to the pixels of the picture: a change that can't be seen isn't published
    private static let step = 1 / (WorkspaceMiniatureView.maxSize.width * 2)

    @MainActor
    init(_ workspace: Workspace) {
        let screen = workspace.workspaceMonitorInfo.visibleRect
        var tiles = Dictionary(workspace.tilesForPicture(), uniquingKeysWith: { _, last in last })
        let tiling = workspace.rootTilingContainer.windowsMostRecentFirst.reversed().compactMap { window in
            tiles.removeValue(forKey: window).map { (window, $0) }
        }
        let floating = workspace.floatingWindowsContainer.windowsMostRecentFirst.reversed().compactMap { window in
            window.lifeStatus.isInhabited ? window.floatingFrameWhenShown.map { (window, $0) } : nil
        }
        var panes: [Pane] = []
        var (before, after) = (0, 0)
        for (window, rect) in tiling + floating {
            let rect = Self.inParts(rect, of: screen)
            if rect.maxX <= 0 || rect.maxY <= 0 {
                before += 1
            } else if rect.minX >= 1 || rect.minY >= 1 {
                after += 1
            } else {
                panes.append(Pane(windowId: window.windowId, appBundleUrl: (window.app as? MacApp)?.bundleUrl, rect: rect))
            }
        }
        self.init(layout: workspace.workspaceLayout, panes: panes, windowsBefore: before, windowsAfter: after, aspectRatio: screen.width / max(screen.height, 1))
    }

    init(layout: WorkspaceLayout, panes: [Pane], windowsBefore: Int = 0, windowsAfter: Int = 0, aspectRatio: CGFloat) {
        self.layout = layout
        self.panes = panes
        self.windowsBefore = windowsBefore
        self.windowsAfter = windowsAfter
        self.aspectRatio = aspectRatio
    }

    private static func inParts(_ rect: Rect, of screen: Rect) -> CGRect {
        func rounded(_ value: CGFloat) -> CGFloat { (value / step).rounded() * step }
        let (x, y) = (rounded((rect.minX - screen.minX) / screen.width), rounded((rect.minY - screen.minY) / screen.height))
        let (maxX, maxY) = (rounded((rect.maxX - screen.minX) / screen.width), rounded((rect.maxY - screen.minY) / screen.height))
        return CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
    }

    /// What the picture shows, for VoiceOver: "scrolling, 2 windows after the screen"
    var spokenText: String {
        func windows(_ count: Int, _ place: String) -> String? {
            count == 0 ? nil : "\(count) \(count == 1 ? "window" : "windows") \(place) the screen"
        }
        return [layout.title.lowercased(), windows(windowsBefore, "before"), windows(windowsAfter, "after")].compactMap(\.self).joined(separator: ", ")
    }

    /// In memory, for the perf log
    var bytes: Int { MemoryLayout<Self>.stride + panes.count * MemoryLayout<Pane>.stride }
}

/// The picture: the screen, and the windows on it with the icons of their apps. In the panel, a window is dragged by its
/// pane to another workspace
@MainActor
struct WorkspaceMiniatureView: View {
    let miniature: WorkspaceMiniature

    /// The screen is as big as it can be in this, in its own proportions
    nonisolated static let maxSize = CGSize(width: 74, height: 44)
    private static let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
    private static let paneShape = RoundedRectangle(cornerRadius: 2.5, style: .continuous)

    private var size: CGSize {
        let width = min(Self.maxSize.width, Self.maxSize.height * miniature.aspectRatio)
        return CGSize(width: width, height: width / miniature.aspectRatio)
    }

    var body: some View {
        let size = size
        ZStack(alignment: .topLeading) {
            ForEach(miniature.panes, id: \.windowId) { pane in
                let frame = CGRect(x: pane.rect.minX * size.width, y: pane.rect.minY * size.height, width: pane.rect.width * size.width, height: pane.rect.height * size.height)
                paneView(pane, frame, onScreen: frame.intersection(CGRect(origin: .zero, size: size)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color.primary.opacity(0.07))
        .clipShape(Self.shape)
        .frame(width: Self.maxSize.width, height: Self.maxSize.height)
    }

    private func paneView(_ pane: WorkspaceMiniature.Pane, _ frame: CGRect, onScreen: CGRect) -> some View {
        Self.paneShape
            .fill(Color(nsColor: .windowBackgroundColor)) // It covers what is behind it
            .overlay { Self.paneShape.fill(Color.primary.opacity(0.16)) }
            .overlay { Self.paneShape.strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5) }
            .padding(0.5) // The gaps of the screen are less than a pixel here: the windows are still told apart
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .overlay(alignment: .topLeading) {
                if let url = pane.appBundleUrl {
                    // In the middle of what is seen of the window
                    let side = min(16, max(7, min(onScreen.width, onScreen.height) - 4))
                    Image(nsImage: AppIconCache.icon(url))
                        .resizable()
                        .frame(width: side, height: side)
                        .offset(x: onScreen.midX - side / 2, y: onScreen.midY - side / 2)
                }
            }
            .modifier(DraggableWindow(windowId: pane.windowId, appBundleUrl: pane.appBundleUrl))
    }
}

/// How many windows of a scrolling workspace are before and after what its picture shows
struct WindowsBeyondTheScreen: View {
    let miniature: WorkspaceMiniature

    var body: some View {
        HStack(spacing: 4) {
            if miniature.windowsBefore > 0 {
                HStack(spacing: 1) { Image(systemName: "chevron.left"); Text("\(miniature.windowsBefore)") }
            }
            if miniature.windowsAfter > 0 {
                HStack(spacing: 1) { Text("\(miniature.windowsAfter)"); Image(systemName: "chevron.right") }
            }
        }
        .font(.system(size: 10, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}

private struct DraggableWindow: ViewModifier {
    let windowId: OpaqueWindowId
    let appBundleUrl: URL?

    func body(content: Content) -> some View {
        content.draggable(PanelDrag.window(windowId).string) {
            if let appBundleUrl {
                Image(nsImage: AppIconCache.icon(appBundleUrl)).resizable().frame(width: 28, height: 28)
            } else {
                Image(systemName: "macwindow").font(.system(size: 20))
            }
        }
    }
}

import Common
import SwiftUI

/// The screen of a workspace with its windows where they are, at any size
struct WorkspaceScreen: View {
    let workspace: WorkspacePicture
    /// How large it's drawn
    let size: CGSize
    let corners: MapCorners
    /// The place of this window is empty: it's held over the map
    var slot: OpaqueWindowId? = nil
    let border: Settings.Appearance.FocusBorder
    /// From close by, the windows have their titles
    var titles: [OpaqueWindowId: String] = [:]
    /// The window under the mouse
    @Binding var pointed: OpaqueWindowId?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corners.ofTheScreen, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.fill(.desktop)
            ForEach(workspace.tiles(in: size), id: \.window.id) { tile in
                WindowTile(tile: tile, corner: corners.ofAWindow, title: titles[tile.window.id], slot: tile.window.id == slot ? border : nil)
                    .offset(x: tile.rect.minX, y: tile.rect.minY)
                    .onPointer { inside in
                        if inside { pointed = tile.window.id } else if pointed == tile.window.id { pointed = nil }
                    }
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape) // The columns of a scrolling workspace go on beyond the screen
    }
}

/// The corners of what is drawn, for the scale of the screen
struct MapCorners: Equatable {
    /// Rounder than to scale: they wouldn't be seen
    let ofAWindow: CGFloat
    /// They go around those of its windows
    let ofTheScreen: CGFloat

    /// - Parameter radius: of the border of the focused window, in points of the monitor. It follows the corners of the windows
    /// - Parameter scale: points of the picture per point of the monitor
    init(radius: Int, scale: CGFloat) {
        ofAWindow = radius == 0 ? 0 : max(CGFloat(radius) * scale * 2.2, 5)
        ofTheScreen = max(ofAWindow + 2, 7)
    }
}

extension WorkspacePicture {
    struct Tile {
        let window: WindowPicture
        let rect: CGRect
        /// The part on the screen, in the tile: a column of a scrolling workspace may be only half there
        let visible: CGRect
        /// In front of another window
        let coversAnother: Bool
    }

    /// The windows that have a place, the one behind all others first, on a screen that is drawn at this size
    func tiles(in size: CGSize) -> [Tile] {
        guard let places else { return [] }
        let byId = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return frontToBack.reversed().reduce(into: []) { tiles, id in
            guard let window = byId[id], let place = places[id] else { return }
            let rect = CGRect(x: place.minX * size.width, y: place.minY * size.height, width: place.width * size.width, height: place.height * size.height)
            // From afar the gap between two windows is less than a point: they are still told apart
            let seen = rect.insetBy(dx: min(Self.seam, rect.width / 4), dy: min(Self.seam, rect.height / 4))
            let visible = seen.intersection(CGRect(origin: .zero, size: size))
            if visible.isNull { return } // A column that is scrolled away
            tiles.append(Tile(
                window: window, rect: seen, visible: visible.offsetBy(dx: -seen.minX, dy: -seen.minY),
                coversAnother: tiles.contains { $0.rect.intersects(seen) },
            ))
        }
    }

    private static let seam: CGFloat = 0.75
}

/// A window: its app, in the middle of what one sees of it
struct WindowTile: View {
    let tile: WorkspacePicture.Tile
    let corner: CGFloat
    /// Under the app, where there is room for it
    var title: String? = nil
    /// Only its place, in the colors of the border, like the place of a window that is dragged on the screen (see ``DropPreview``)
    var slot: Settings.Appearance.FocusBorder? = nil

    var body: some View {
        let (size, visible) = (tile.rect.size, tile.visible)
        let shape = RoundedRectangle(cornerRadius: min(corner, min(size.width, size.height) / 2), style: .continuous)
        let icon = min(max(min(visible.width, visible.height) * 0.4, 9), Self.largestIcon)
        ZStack {
            if let slot {
                shape.fill(slot.color.style).opacity(0.14)
                shape.strokeBorder(slot.color.style, lineWidth: 1.5)
            } else {
                shape.fill(.windowFill).shadow(color: .black.opacity(tile.coversAnother ? 0.35 : 0), radius: min(size.height * 0.08, 14), y: min(size.height * 0.03, 5))
                shape.strokeBorder(.windowEdge, lineWidth: 0.75)
                if let url = tile.window.appBundleUrl, let bitmap = AppIconCache.bitmap(url, side: Int(Self.largestIcon * 2)) {
                    Image(decorative: bitmap, scale: 2).resizable().interpolation(.high).frame(width: icon, height: icon)
                        .position(x: visible.midX, y: visible.midY)
                }
                if let title, visible.width > Self.titled, visible.height > Self.titled {
                    Text(title).font(.caption13).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle).frame(width: visible.width - 24)
                        .position(x: visible.midX, y: visible.midY + icon / 2 + 18)
                        .transition(.opacity)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(.rect)
    }

    private static let largestIcon: CGFloat = 72
    /// A smaller window has no room for its title
    private static let titled: CGFloat = 120
}

/// The border of the window that has the focus. One for all: it travels to the next window
struct FocusRing: View {
    let rect: CGRect
    let corner: CGFloat
    /// Points of the picture per point of the monitor
    let scale: CGFloat
    let border: Settings.Appearance.FocusBorder

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(border.color.style, lineWidth: max(CGFloat(border.width) * scale * 1.4, 1.5))
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .opacity(border.isEnabled ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

import AppKit
import Common
import SwiftUI

/// What a style of the menu bar item shows of the focused workspace, next to its name. Drawn at twice its size in points, like the
/// whole item (``MenuBarItemContent``). An equal one stays where it is while the name changes
protocol BesideTheName: Equatable, Sendable {
    /// - Parameter workspace: the focused one. nil: there is none
    @MainActor init(_ workspace: WorkspacePicture?)

    /// Between the name and this
    static var gap: CGFloat { get }
    /// 0: nothing to show, the gap goes too
    var width: CGFloat { get }

    func draw(_ context: GraphicsContext, x: CGFloat, midY: CGFloat, _ motion: BesideMotion)
}

enum BesideMotion {
    case still
    /// From 0 to 1
    case leaving(CGFloat), arriving(CGFloat)
}

// MARK: - The name

/// The name of the focused workspace on a tile, and what the style shows next to it. The new name pushes the old one up
struct FocusedWorkspace<Beside: BesideTheName>: View {
    let state: MenuBarState
    let from: MenuBarState?
    let progress: Double
    let color: Color

    /// The old name is still partly on the tile while it fades
    private var pushDistance: CGFloat { 22 }

    var body: some View {
        let t = CGFloat(progress)
        let newWorkspace = state.focusedWorkspace
        let oldWorkspace = from.map { $0.focusedWorkspace } ?? newWorkspace
        let (newName, oldName) = (newWorkspace?.name ?? "", oldWorkspace?.name ?? "")
        let (new, old) = (Beside(newWorkspace), Beside(oldWorkspace))
        let tileWidth = lerp(NameTile.width(oldName), NameTile.width(newName), t)
        let besideWidth = new == old ? new.width : lerp(old.width, new.width, t)
        let midY = MenuBarItemContent.height / 2
        let tile = CGRect(x: 0, y: midY - NameTile.height / 2, width: tileWidth, height: NameTile.height)
        let besideX = tile.maxX + Beside.gap
        return Canvas { context, _ in
            context.drawLayer { layer in
                let path = NameTile.path(tile)
                layer.fill(path, with: .color(color))
                layer.clip(to: path)
                layer.blendMode = .destinationOut
                let center = CGPoint(x: tile.midX, y: tile.midY)
                if oldName != newName {
                    var gone = layer
                    gone.opacity = 1 - t
                    gone.draw(NameTile.text(oldName), at: CGPoint(x: center.x, y: center.y - pushDistance * t), anchor: .center)
                    layer.opacity = t
                    layer.draw(NameTile.text(newName), at: CGPoint(x: center.x, y: center.y + pushDistance * (1 - t)), anchor: .center)
                } else {
                    layer.draw(NameTile.text(newName), at: center, anchor: .center)
                }
            }
            if new == old {
                new.draw(context, x: besideX, midY: midY, .still)
            } else {
                old.draw(context, x: besideX, midY: midY, .leaving(t))
                new.draw(context, x: besideX, midY: midY, .arriving(t))
            }
        }
        .frame(width: tileWidth + (besideWidth > 0 ? Beside.gap + besideWidth : 0), height: MenuBarItemContent.height)
        .foregroundStyle(color) // For what is drawn with `.foreground`
    }
}

/// The tile of the focused workspace, with its name cut out of it: it has the color of whatever is behind
enum NameTile {
    static let height: CGFloat = 32
    static let fontSize: CGFloat = 22

    @MainActor
    static func width(_ name: String) -> CGFloat { max(height, textWidth(name, size: fontSize, weight: .bold) + 16) }

    static func path(_ rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: 9, style: .continuous) }

    static func text(_ name: String) -> Text { Text(name).font(.system(size: fontSize, weight: .bold, design: .rounded)).foregroundStyle(.black) }
}

// MARK: - The apps

/// The icons of the apps in a row, in the order of the layout. The new ones come in one after the other
struct AppRow: BesideTheName {
    private let apps: [URL]
    private let icons: [Image]

    static let gap: CGFloat = 6
    private static let maxIcons = 3
    private static let iconSize: CGFloat = 30
    private static let iconGap: CGFloat = 3

    @MainActor
    init(_ workspace: WorkspacePicture?) {
        apps = Array((workspace?.appBundleUrls ?? []).prefix(Self.maxIcons))
        icons = appIcons(apps, side: Self.iconSize)
    }

    static func == (a: Self, b: Self) -> Bool { a.apps == b.apps }

    var width: CGFloat { icons.isEmpty ? 0 : CGFloat(icons.count) * Self.iconSize + CGFloat(icons.count - 1) * Self.iconGap }

    func draw(_ context: GraphicsContext, x: CGFloat, midY: CGFloat, _ motion: BesideMotion) {
        for (index, icon) in icons.enumerated() {
            let rect = CGRect(x: x + CGFloat(index) * (Self.iconSize + Self.iconGap), y: midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
            var context = context
            switch motion {
                case .still: context.draw(icon, in: rect)
                case .leaving(let t):
                    context.opacity = 1 - t
                    context.draw(icon, in: rect.offsetBy(dx: 0, dy: -8 * t))
                case .arriving(let t):
                    let local = min(1, max(0, (t - 0.12 * CGFloat(index)) / 0.7)) // One after the other
                    context.opacity = local
                    context.draw(icon, in: rect.offsetBy(dx: 0, dy: 10 * (1 - local)))
            }
        }
    }
}

/// The icons of the apps as a deck of cards: the app in front on top, the others look out behind it, in the order of the layout. A
/// new deck is fanned out
struct AppDeck: BesideTheName {
    private let apps: [URL]
    private let icons: [Image]

    static let gap: CGFloat = 8
    private static let maxIcons = 5
    private static let iconSize: CGFloat = 32
    /// How far an icon looks out behind the one on it
    private static let step: CGFloat = 18

    @MainActor
    init(_ workspace: WorkspacePicture?) {
        let all = workspace?.appBundleUrls ?? []
        let front = workspace?.windows.first { $0.id == workspace?.frontToBack.first }?.appBundleUrl
        apps = Array((all.filter { $0 == front } + all.filter { $0 != front }).prefix(Self.maxIcons))
        icons = appIcons(apps, side: Self.iconSize)
    }

    static func == (a: Self, b: Self) -> Bool { a.apps == b.apps }

    var width: CGFloat { icons.isEmpty ? 0 : Self.iconSize + CGFloat(icons.count - 1) * Self.step }

    func draw(_ context: GraphicsContext, x: CGFloat, midY: CGFloat, _ motion: BesideMotion) {
        let (opacity, fan): (CGFloat, CGFloat) = switch motion {
            case .still: (1, 1)
            case .leaving(let t): (1 - t, 1)
            case .arriving(let t): (t, t)
        }
        var context = context
        context.opacity = opacity
        context.drawLayer { layer in
            for (index, icon) in icons.enumerated().reversed() {
                let rect = CGRect(x: x + CGFloat(index) * Self.step * fan, y: midY - Self.iconSize / 2, width: Self.iconSize, height: Self.iconSize)
                // A line around the card, cut out of the one behind it. An icon has a transparent edge of its own
                layer.cutOut(Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 10, style: .continuous))
                layer.draw(icon, in: rect)
            }
        }
    }
}

@MainActor
private func appIcons(_ apps: [URL], side: CGFloat) -> [Image] {
    apps.compactMap { AppIconCache.bitmap($0, side: Int(side)).map { Image(decorative: $0, scale: 1) } }
}

// MARK: - The windows

/// The windows where they are on the screen, the one in front lit
struct WindowMap: BesideTheName {
    private let content: Content

    private enum Content: Equatable {
        /// Nobody watches where the windows are (see ``Desk/watchFocusedWorkspace(pixels:)``): not the same as an empty workspace
        case unknown
        /// Drawn as an outline
        case empty
        /// From the back to the front
        case windows([CGRect])
    }

    static let gap: CGFloat = 8
    /// Also in pixels: the item is drawn at twice its size in points
    static let size = CGSize(width: 54, height: 32)
    /// The gaps of the layout are less than a pixel here
    private static let windowGap: CGFloat = 3
    /// Of a window that is big enough for it
    private static let maxCornerRadius: CGFloat = 4

    @MainActor
    init(_ workspace: WorkspacePicture?) {
        content = if let workspace, !workspace.windows.isEmpty {
            if let places = workspace.places { .windows(workspace.frontToBack.reversed().compactMap { places[$0].map(Self.rect) }) } else { .unknown }
        } else {
            .empty
        }
    }

    var width: CGFloat { Self.size.width }

    /// The gap is between two windows, not at the edges of the screen
    private static func rect(_ place: CGRect) -> CGRect {
        let (width, height) = (size.width + windowGap, size.height + windowGap)
        let (left, top) = ((place.minX * width).rounded(), (place.minY * height).rounded())
        let (right, bottom) = ((place.maxX * width).rounded() - windowGap, (place.maxY * height).rounded() - windowGap)
        // A tiny floating window is still a dot, as big as a gap
        return CGRect(x: left, y: top, width: max(windowGap, right - left), height: max(windowGap, bottom - top))
    }

    func draw(_ context: GraphicsContext, x: CGFloat, midY: CGFloat, _ motion: BesideMotion) {
        let screen = CGRect(origin: CGPoint(x: x, y: midY - Self.size.height / 2), size: Self.size)
        var context = context
        context.opacity = switch motion {
            case .still: 1
            case .leaving(let t): 1 - t
            case .arriving(let t): t
        }
        context.drawLayer { layer in
            guard case .windows(let windows) = content else {
                if content == .empty {
                    layer.opacity = 0.5
                    layer.stroke(Path(roundedRect: screen.insetBy(dx: 1, dy: 1), cornerRadius: 5, style: .continuous), with: .foreground, lineWidth: 2)
                }
                return
            }
            layer.clip(to: Path(roundedRect: screen, cornerRadius: 6, style: .continuous)) // A column that is partly on the screen
            for (index, window) in windows.enumerated() {
                let rect = window.offsetBy(dx: screen.minX, dy: screen.minY)
                let radius = min(Self.maxCornerRadius, rect.width / 2, rect.height / 2)
                // Two windows that lie on each other are told apart by a line around the one in front
                layer.cutOut(Path(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: radius + 2, style: .continuous))
                var shape = layer
                shape.opacity = index == windows.count - 1 ? 1 : 0.38
                shape.fill(Path(roundedRect: rect, cornerRadius: radius, style: .continuous), with: .foreground)
            }
        }
    }
}

extension GraphicsContext {
    /// Of what the layer has so far
    fileprivate func cutOut(_ path: Path) {
        var context = self
        context.blendMode = .destinationOut
        context.fill(path, with: .color(.black))
    }
}

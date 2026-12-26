@testable import AppBundle
import Common
import SwiftUI

/// The screen of the invented desk: the windows where MarSpace puts them, and what it adds to the screen itself (the border, the menu bar item, the
/// panel). The wallpaper has the colors of the icon
struct DesktopScene: View {
    struct Shown: Identifiable, Equatable {
        let id: OpaqueWindowId
        let app: DemoDesk.App
        let title: String
        /// On the screen without the menu bar
        var frame: CGRect
        var isFocused: Bool
        var opacity = 1.0
        /// macOS lets a new window grow
        var scale = 1.0
        /// How much is left of the flash of a window that a move put elsewhere (`MoveFlash`)
        var flash = 0.0
    }

    /// Without the menu bar
    let size: CGSize
    /// The one in front is the last one
    let windows: [Shown]
    let border: AppBundle.Settings.Appearance.FocusBorder
    /// The menu bar item, at twice its size
    let item: CGImage?
    var panel: CGImage? = nil
    static let menuBar: CGFloat = 32

    var body: some View {
        ZStack(alignment: .topLeading) {
            Wallpaper()
            ZStack(alignment: .topLeading) {
                ForEach(windows) { window in
                    ZStack(alignment: .topLeading) {
                        if window.isFocused { frame(window, width: CGFloat(border.width)) }
                        if window.flash > 0 { frame(window, width: CGFloat(border.width * MoveFlash.timesTheBorder)).opacity(window.flash) }
                        DemoWindow(app: window.app, title: window.title, isFocused: window.isFocused, corner: CGFloat(border.radius))
                            .frame(width: window.frame.width, height: window.frame.height)
                            .shadow(color: .black.opacity(window.isFocused ? 0.35 : 0.2), radius: window.isFocused ? 16 : 8, y: window.isFocused ? 8 : 4)
                            .offset(x: window.frame.minX, y: window.frame.minY)
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .compositingGroup() // As one picture: the border isn't seen through a window that comes in
                    .scaleEffect(window.scale, anchor: UnitPoint(x: window.frame.midX / size.width, y: window.frame.midY / size.height))
                    .opacity(window.opacity)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .offset(y: Self.menuBar)
            menuBarOfTheScreen
            if let panel {
                Image(decorative: panel, scale: Offscreen.scale)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 16).padding(.top, Self.menuBar + 2)
            }
        }
        .frame(width: size.width, height: size.height + Self.menuBar, alignment: .topLeading)
        .clipped()
    }

    /// Like the panel of the border: as wide as the border around the window, below it
    private func frame(_ window: Shown, width: CGFloat) -> some View {
        let outside = window.frame.insetBy(dx: -width, dy: -width)
        return RoundedRectangle(cornerRadius: CGFloat(border.radius) + width).fill(border.color.style)
            .frame(width: outside.width, height: outside.height).offset(x: outside.minX, y: outside.minY)
    }

    private var menuBarOfTheScreen: some View {
        HStack(spacing: 20) {
            Text(windows.last { $0.isFocused }?.app.name ?? "Finder").fontWeight(.bold)
            ForEach(["File", "Edit", "View", "Window", "Help"], id: \.self) { Text($0) }
            Spacer()
            if let item { Image(decorative: item, scale: Offscreen.scale) }
            HStack(spacing: 16) {
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent")
                Text("Sat 9:41").monospacedDigit()
            }
        }
        .font(.system(size: 14)).foregroundStyle(.white).padding(.horizontal, 20).frame(height: Self.menuBar).background(.black.opacity(0.22))
    }
}

/// The night blue of the icon, with its light from the top left and the colors of the border at the horizon
struct Wallpaper: View {
    var body: some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height)
            ZStack {
                LinearGradient(colors: [Color(rgb: 0x1C2551), Color(rgb: 0x0B1024)], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(rgb: 0x5A7BFF).opacity(0.38), .clear], center: UnitPoint(x: 0.12, y: 0.02), startRadius: 0, endRadius: reach * 0.75)
                RadialGradient(colors: [Color(rgb: 0x22E6C8).opacity(0.24), .clear], center: UnitPoint(x: 0.95, y: 1.05), startRadius: 0, endRadius: reach * 0.6)
            }
        }
    }
}

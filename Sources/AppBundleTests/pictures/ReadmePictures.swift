@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

/// Where the pictures go. nil: nobody asked for them
let pictureFolder = ProcessInfo.processInfo.environment["README_PICTURES"].map { URL(filePath: $0) }

/// Draws the pictures of the README: `script/readme-pictures.sh`. Not a test of anything, it only runs when it's asked for
@MainActor
@Suite(.serializedGlobally, .enabled(if: pictureFolder != nil))
struct ReadmePictures {
    @Test func testTheWindow() async throws {
        let desk = try await DemoDesk.ofTwoMonitors()
        try await window(desk, "window-map", .light) { _ in }
        try await window(desk, "window-shortcuts", .light) { $0.go(to: .shortcuts) }
        try await window(desk, "window-rules", .dark) { $0.go(to: .rules) }
        try await window(desk, "window-look", .dark) { $0.go(to: .look) }
        try await window(desk, "window-scrolling", .light) { $0.comeCloser(to: "R") }
        try await window(desk, "window-search", .dark) { $0.toggleSearch() } then: { $0.search?.query = "terminla" }
    }

    /// - Parameter then: once what was opened is there
    private func window(
        _ desk: DemoDesk, _ name: String, _ scheme: ColorScheme, _ open: (WindowModel) -> Void, then type: (WindowModel) -> Void = { _ in },
    ) async throws {
        try await desk.window(CGSize(width: 1280, height: 860), scheme) { window, model in
            open(model)
            try await Offscreen.settle(window)
            type(model)
            try await Offscreen.settle(window)
            try write(Offscreen.image(of: window), name)
        }
    }

    @Test func testTheDesktop() async throws {
        let size = CGSize(width: 1280, height: 768)
        var desk = try await DemoDesk.ofOneMonitor(size)
        try await desk.open("T", [(.safari, "Weather"), (.xcode, "Forecast.swift"), (.terminal, "swift test")])
        try await desk.run("focus left")
        try await desk.run("focus right")
        let panel = try await Offscreen.image(of: PanelWindow.content(PanelModel(exits: ExitsForTest().exits), maxHeight: size.height), .dark)
        let scene = DesktopScene(size: size, windows: desk.shown, border: desk.store.settings.appearance.focusBorder, item: Film.menuBarItem, panel: panel)
        try await write(Offscreen.image(of: scene, .light), "desktop")
    }

    /// The pictures of `desktop.gif`, for ffmpeg
    @Test func testTheFilm() async throws {
        let (film, desk) = try await Film.ofAnHour()
        let border = desk.store.settings.appearance.focusBorder
        try await film.write(to: #require(pictureFolder).appending(path: "film"), picturesPerSecond: 25) { time in
            let (shot, windows) = film.shot(at: time)
            let scene = DesktopScene(size: Film.screen, windows: windows, border: border, item: shot.item).overlay(alignment: .bottom) {
                HStack(spacing: 14) {
                    if let keys = shot.keys { KeysOfTheFilm(keys: keys) }
                    Text(shot.caption).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 16).frame(height: 50)
                .background(Color(rgb: 0x0B1024).opacity(0.94), in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.2), lineWidth: 1) }
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6).padding(.bottom, 26)
            }
            return try await Offscreen.image(of: scene, .dark, settle: .zero)
        }
    }

    private func write(_ image: CGImage, _ name: String) throws {
        try image.write(to: #require(pictureFolder).appending(path: "\(name).png"))
    }
}

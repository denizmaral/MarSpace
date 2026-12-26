@testable import AppBundle
import AppKit
import Common
import HotKey
import SwiftUI

/// What is seen on the invented desk while commands run, one after the other. The windows are where MarSpace puts them, and what moves takes the time that
/// it takes on a real screen
@MainActor
struct Film {
    enum Change: Equatable {
        /// Everything is in its place in the next picture: MarSpace doesn't animate its tiles
        case atOnce
        /// The last window is new, macOS lets it grow
        case opens
        /// Two windows traded their places: they flash (`MoveFlash`)
        case trades
        /// The columns slide (`ScrollAnimation`)
        case slides
    }

    struct Shot {
        let start: TimeInterval
        let windows: [DesktopScene.Shown]
        let item: CGImage?
        let keys: KeyChord?
        let caption: String
        let change: Change
    }

    /// Of the windows that macOS opens, about
    private static let opening: TimeInterval = 0.2
    private(set) var shots: [Shot] = []
    private(set) var duration: TimeInterval = 0

    /// The desk as it is now is seen for a while
    mutating func shoot(_ desk: DemoDesk, _ change: Change, for time: TimeInterval, keys: KeyChord? = nil, _ caption: String) {
        shots.append(Shot(start: duration, windows: desk.shown, item: Self.menuBarItem, keys: keys, caption: caption, change: change))
        duration += time
    }

    static var menuBarItem: CGImage? {
        MenuBarItemContent(state: TrayMenuModel.shared.menuBarStateForPreview(in: .pills), transition: nil, color: .white).cgImage
    }

    func shot(at time: TimeInterval) -> (shot: Shot, windows: [DesktopScene.Shown]) {
        let index = shots.lastIndex { $0.start <= time } ?? 0
        let shot = shots[index]
        let time = time - shot.start
        var windows = shot.windows
        let before = index > 0 ? Dictionary(shots[index - 1].windows.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first }) : [:]
        switch shot.change {
            case .atOnce: break
            case .opens:
                let progress = min(1, time / Self.opening)
                let last = windows.indices.last { windows[$0].isFocused }
                if let last { (windows[last].opacity, windows[last].scale) = (progress, 0.92 + 0.08 * ScrollAnimation.eased(progress)) }
            case .trades: // The app fades by the `.easeIn` of Core Animation, this is close to it
                let progress = min(1, time / MoveFlash.duration)
                for index in windows.indices where windows[index].frame != before[windows[index].id] { windows[index].flash = 1 - progress * progress }
            case .slides:
                let progress = min(1, time / (ScrollAnimation.duration / .seconds(1)))
                for index in windows.indices {
                    guard let from = before[windows[index].id]?.minX else { continue }
                    windows[index].frame.origin.x = from + (windows[index].frame.minX - from) * ScrollAnimation.eased(progress)
                }
        }
        return (shot, windows)
    }

    /// Writes the pictures that differ from the one before, and the list of them with their times for ffmpeg (its concat demuxer)
    /// - Parameter draw: a picture at a time
    func write(to folder: URL, picturesPerSecond: Double, _ draw: (TimeInterval) async throws -> CGImage) async throws {
        var list = "ffconcat version 1.0\n"
        var last: (picture: Picture, file: String, count: Int)? = nil
        func end() {
            if let last { list += "file \(last.file)\nduration \(Double(last.count) / picturesPerSecond)\n" }
        }
        for index in 0 ..< Int(duration * picturesPerSecond) {
            let time = Double(index) / picturesPerSecond
            let (shot, windows) = shot(at: time)
            let picture = Picture(start: shot.start, windows: windows)
            if picture == last?.picture {
                last?.count += 1
                continue
            }
            end()
            let file = "\(index).png"
            try await draw(time).write(to: folder.appending(path: file))
            last = (picture, file, 1)
        }
        end()
        if let last { list += "file \(last.file)\n" } // Without it, the last one has no time
        try list.write(to: folder.appending(path: "pictures.ffconcat"), atomically: true, encoding: .utf8)
    }

    // periphery:ignore - the properties are only compared (Equatable)
    private struct Picture: Equatable {
        let start: TimeInterval
        let windows: [DesktopScene.Shown]
    }
}

extension Film {
    static let screen = CGSize(width: 960, height: 568)

    /// Windows that tile themselves, the keys that go to them and move them, a workspace for everything, and columns that scroll
    static func ofAnHour() async throws -> (film: Film, desk: DemoDesk) {
        var desk = try await DemoDesk.ofOneMonitor(screen)
        let columns = try await desk.open("R", [(.safari, "Weather"), (.preview, "The hut above the lake.pdf"), (.notes, "For the weekend"), (.photos, "Library")])
        try await desk.run("workspace-layout scrolling")
        try await desk.focus(columns[1])
        try await desk.run("workspace T")

        var film = Film()
        func press(_ key: Key, with modifiers: KeyChord.Modifiers = [], _ change: Change, for time: TimeInterval, _ caption: String) async throws {
            let keys = KeyChord(modifiers.union([.control, .option]), key)
            try await desk.press(keys)
            film.shoot(desk, change, for: time, keys: keys, caption)
        }
        for (app, title) in [(DemoDesk.App.safari, "Weather"), (.xcode, "Forecast.swift"), (.terminal, "swift test")] {
            try await desk.open(app, title)
            film.shoot(desk, .opens, for: 1.1, "Open an app, and it finds its place")
        }
        let goTo = "Go to a window with the arrow keys"
        try await press(.upArrow, .atOnce, for: 0.9, goTo)
        try await press(.leftArrow, .atOnce, for: 1.1, goTo)
        let move = "Add ⇧ to move it"
        try await press(.rightArrow, with: .shift, .trades, for: 1.2, move)
        try await press(.leftArrow, with: .shift, .trades, for: 1.2, move)
        let workspaces = "Every workspace has its key"
        try await press(.m, .atOnce, for: 1, workspaces)
        try await press(.c, .atOnce, for: 1, workspaces)
        let scrolling = "Or let the windows scroll"
        try await press(.r, .atOnce, for: 1.2, scrolling)
        try await press(.rightArrow, .slides, for: 0.9, scrolling)
        try await press(.rightArrow, .slides, for: 0.9, scrolling)
        try await press(.leftArrow, .slides, for: 1.2, scrolling)
        return (film, desk)
    }
}

/// The keys that are pressed, and what for. Not a part of MarSpace
struct KeysOfTheFilm: View {
    let keys: KeyChord
    var size: CGFloat = 30

    var body: some View {
        HStack(spacing: size * 0.2) {
            ForEach(keys.modifiers.symbols + [KeyLabels.label(keys.key)], id: \.self) { key in
                Text(key).font(.system(size: size * 0.55, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.14), in: .rect(cornerRadius: size * 0.24))
                    .overlay { RoundedRectangle(cornerRadius: size * 0.24).strokeBorder(.white.opacity(0.28), lineWidth: 1) }
            }
        }
    }
}

import AppKit
import Common
import Observation

/// Who draws where the windows are holds it for as long as it draws. See ``Desk/watch(_:pixels:)``
@MainActor
final class DeskWatch {
    fileprivate var scope: PlacesOfThePicture

    fileprivate init(scope: PlacesOfThePicture) { self.scope = scope }
}

/// Who shows the titles of the windows holds it for as long as it does. See ``Desk/watchTitles()``
@MainActor
final class DeskTitlesWatch {
    fileprivate init() {}
}

/// The one owner of the picture that the UI is drawn from. The refresh sessions take it after every change of the model. It doesn't
/// know who draws from it
@MainActor
@Observable
final class Desk {
    static let shared = Desk()

    private init() {}

    private(set) var picture = DeskPicture()

    /// What the desk looks like once the window that is held is dropped where it is now. nil: as it is
    private(set) var pictureOfTheDrop: DeskPicture? = nil
    /// What the drop does
    @ObservationIgnored private var drop: DeskAction? = nil

    /// The titles of the windows in the picture, while somebody watches them: as far as their apps have told them by now
    private(set) var titles: [OpaqueWindowId: String] = [:]

    /// The windows in the picture that had the focus since MarSpace started, the last one first. The trees know the order within a
    /// workspace only
    @ObservationIgnored private(set) var recentWindows: [OpaqueWindowId] = []

    /// Weak: a view that is gone can't leave its watch behind
    @ObservationIgnored private var watches: [Weak<DeskWatch>] = []
    @ObservationIgnored private var titleWatches: [Weak<DeskTitlesWatch>] = []
    /// The windows whose titles were asked, for the watches of now
    @ObservationIgnored private var askedForTitles: Set<OpaqueWindowId> = []

    private struct Weak<Watch: AnyObject> {
        weak var watch: Watch?
    }

    /// The picture has the places of the windows while somebody holds a watch. Without one they take no time and no memory
    ///
    /// - Parameter pixels: the size of the largest workspace that is drawn. A window that moves by less changes nothing in it
    func watch(_ workspaces: PlacesOfThePicture.Workspaces, pixels: CGSize) -> DeskWatch {
        let watch = DeskWatch(scope: PlacesOfThePicture(workspaces: workspaces, pixels: pixels))
        watches.append(Weak(watch: watch))
        takePicture()
        return watch
    }

    /// The titles come from the apps, one after the other: they are there a little later, those of an app that doesn't answer in time never.
    /// Each new watch asks for all of them again, since a title changes without a word
    func watchTitles() -> DeskTitlesWatch {
        let watch = DeskTitlesWatch()
        titleWatches.append(Weak(watch: watch))
        askedForTitles = []
        followTitles()
        return watch
    }

    /// Asks for the titles of the windows that joined the picture, and forgets those of the ones that left it
    private func followTitles() {
        titleWatches.removeAll { $0.watch == nil }
        let windows = titleWatches.isEmpty ? [] : Set(picture.workspaces.flatMap(\.windows).map(\.id))
        let known = titles.filter { windows.contains($0.key) }
        if known.count != titles.count { titles = known }
        let new = windows.subtracting(askedForTitles)
        askedForTitles = windows
        if new.isEmpty { return }
        let apps = Array(new.compactMap { Window.get(byId: $0) }.grouped(by: \.app.pid).values)
        let cost = SessionAxCost("titles of \(new.count) windows") // Outside of the sessions: its calls are a line of their own in the perf log
        Task.startUnstructured { @MainActor in
            defer { cost.sessionDidFinish() }
            try await AxStats.$session.withValue(cost) {
                _ = try await apps.mapConcurrently { windows in self.take(try await windows.first?.app.titles(of: windows.map(\.windowId)) ?? [:]) }
            }
        }
    }

    private func take(_ new: [OpaqueWindowId: String]) {
        let titles = titles.merging(new.filter { askedForTitles.contains($0.key) }) { _, new in new }
        if titles != self.titles { self.titles = titles }
    }

    /// The places are those with these gaps for as long as the watch is held: the map follows a slider at once, the windows follow the settings
    /// once they are applied
    func layOut(with gaps: Gaps, for watch: DeskWatch) {
        if watch.scope.gaps == gaps { return }
        watch.scope.gaps = gaps
        takePicture()
    }

    /// What happens to a window that is dropped at this place on a picture of the workspace, in parts of its screen: it goes to that place among
    /// the tiles. On another workspace that has none for it, or beside its screen (on its name), it's placed like a new window. Asked at every
    /// step of the mouse
    /// - Returns: nil: it goes back
    func action(dropping window: OpaqueWindowId, on workspace: String, at part: CGPoint) -> DeskAction? {
        guard let held = Window.get(byId: window), let source = held.nodeWorkspace else { return nil }
        let isElsewhere = source.name != workspace
        let isOnTheScreen = CGRect(x: 0, y: 0, width: 1, height: 1).contains(part)
        if !isElsewhere || isOnTheScreen, let target = isElsewhere ? Workspace.all.first(where: { $0.name == workspace }) : source {
            let start = ContinuousClock.now
            let drop = target.drop(of: held, at: part)
            let duration = ContinuousClock.now - start
            if duration > Self.budget { perfLogger.error("slow: place of the drop: us=\(Int(duration / .microseconds(1)))") }
            if let drop { return .placeWindow(window, drop) }
        }
        return isElsewhere ? .moveWindow(window, toWorkspace: workspace) : nil
    }

    /// A window is held where dropping it does this: ``pictureOfTheDrop`` follows every change of the desk until it is let go
    func hold(for drop: DeskAction) {
        self.drop = drop
        takePictureOfTheDrop()
    }

    func letGo() {
        drop = nil
        takePictureOfTheDrop()
    }

    private func takePictureOfTheDrop() {
        let start = ContinuousClock.now
        pictureOfTheDrop = drop.flatMap { DeskPicture.after($0, places: scope) }
        if let pictureOfTheDrop { log("picture of the drop", pictureOfTheDrop, ContinuousClock.now - start) }
    }

    private var scope: PlacesOfThePicture? { PlacesOfThePicture(all: watches.compactMap { $0.watch?.scope }) }

    /// After the last step of the model in every session, before the layout: that one asks the apps, and the UI must not wait for
    /// them. Asks no app itself. An equal picture isn't published: `@Observable` compares it
    func takePicture() {
        watches.removeAll { $0.watch == nil }
        let start = ContinuousClock.now
        picture = DeskPicture.now(places: scope)
        log("picture of the desk", picture, ContinuousClock.now - start)
        if drop != nil { takePictureOfTheDrop() }
        rememberTheFocus()
        if !titles.isEmpty || !titleWatches.isEmpty { followTitles() }
    }

    private func rememberTheFocus() {
        guard let focused = picture.focusedWorkspace?.frontToBack.first, focused != recentWindows.first else { return }
        let windows = Set(picture.workspaces.flatMap(\.windows).map(\.id))
        recentWindows = [focused] + recentWindows.filter { $0 != focused && windows.contains($0) }
    }

    /// The layout reads the frames of the floating windows. If one moved, its place is another one now
    func layoutDidFinish() {
        if watches.contains(where: { $0.watch != nil }) { takePicture() }
    }

    /// For one picture, on the main actor, which draws the frames of the animations too. A session takes up to two of the desk, and one of the drop
    /// with each while a window is held: with this budget they take at most half of a frame of 60 Hz. What they take:
    /// `dev-docs/window-architecture.md`, "Measured"
    private static let budget: Duration = .milliseconds(2)

    private func log(_ name: String, _ picture: DeskPicture, _ duration: Duration) {
        let windows = picture.workspaces.map(\.windows.count).reduce(0, +)
        let places = picture.workspaces.lazy.map { $0.places?.count ?? 0 }.reduce(0, +)
        let message = "\(name): us=\(Int(duration / .microseconds(1))) workspaces=\(picture.workspaces.count) windows=\(windows) places=\(places) watches=\(watches.count)"
        if duration > Self.budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }
}

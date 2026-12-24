import AppKit
import Common
import Observation

/// Who draws where the windows are holds it for as long as it draws. See ``Desk/watch(_:pixels:)``
@MainActor
final class DeskWatch {
    fileprivate var scope: PlacesOfThePicture

    fileprivate init(scope: PlacesOfThePicture) { self.scope = scope }
}

/// The one owner of the picture that the UI is drawn from. The refresh sessions take it after every change of the model. It doesn't
/// know who draws from it
@MainActor
@Observable
final class Desk {
    static let shared = Desk()

    private init() {}

    private(set) var picture = DeskPicture()

    /// Weak: a view that is gone can't leave its watch behind
    @ObservationIgnored private var watches: [WeakWatch] = []

    private struct WeakWatch {
        weak var watch: DeskWatch?
    }

    /// The picture has the places of the windows while somebody holds a watch. Without one they take no time and no memory
    ///
    /// - Parameter pixels: the size of the largest workspace that is drawn. A window that moves by less changes nothing in it
    func watch(_ workspaces: PlacesOfThePicture.Workspaces, pixels: CGSize) -> DeskWatch {
        let watch = DeskWatch(scope: PlacesOfThePicture(workspaces: workspaces, pixels: pixels))
        watches.append(WeakWatch(watch: watch))
        takePicture()
        return watch
    }

    /// The places are those with these gaps for as long as the watch is held: the map follows a slider at once, the windows follow the settings
    /// once they are applied
    func layOut(with gaps: Gaps, for watch: DeskWatch) {
        if watch.scope.gaps == gaps { return }
        watch.scope.gaps = gaps
        takePicture()
    }

    /// After the last step of the model in every session, before the layout: that one asks the apps, and the UI must not wait for
    /// them. Asks no app itself. An equal picture isn't published: `@Observable` compares it
    func takePicture() {
        watches.removeAll { $0.watch == nil }
        let start = ContinuousClock.now
        picture = DeskPicture.now(places: PlacesOfThePicture(all: watches.compactMap { $0.watch?.scope }))
        log(ContinuousClock.now - start)
    }

    /// The layout reads the frames of the floating windows. If one moved, its place is another one now
    func layoutDidFinish() {
        if watches.contains(where: { $0.watch != nil }) { takePicture() }
    }

    /// A session takes up to two pictures, on the main actor, which draws the frames of the animations too, one every 16 ms: together they
    /// take at most a quarter of a frame. A picture took 0.3 ms with 31 workspaces and 51 windows in a debug build (2026-12-23)
    private static let budget: Duration = .milliseconds(2)

    private func log(_ duration: Duration) {
        let windows = picture.workspaces.map(\.windows.count).reduce(0, +)
        let places = picture.workspaces.lazy.map { $0.places?.count ?? 0 }.reduce(0, +)
        let message = "picture of the desk: us=\(Int(duration / .microseconds(1))) workspaces=\(picture.workspaces.count) windows=\(windows) places=\(places) watches=\(watches.count)"
        if duration > Self.budget {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.debug("\(message, privacy: .public)")
        }
    }

    func setPictureForTest(_ picture: DeskPicture) {
        check(isUnitTest)
        self.picture = picture
    }
}

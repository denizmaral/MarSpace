import AppKit
import Common
import SwiftUI

/// Everything the menu bar item shows. The item is drawn from it alone (``MenuBarItemContent``), so the state before a
/// change is all it takes to animate the change
struct MenuBarState: Equatable {
    let style: MenuBarStyle
    /// With the favorites, and without the order and the places of the windows if the style doesn't show them: the item isn't drawn
    /// again for another window in front, or for one that moved
    let desk: DeskPicture
    /// See ``Health/Trouble/needsTheUser``
    let needsTheUser: Bool
    /// See ``ExperimentalUISettings/favoriteWorkspaces``
    let favorites: [String]
    /// See ``ExperimentalUISettings/groupsWorkspacesByMonitor``
    let groupsByMonitor: Bool

    init(style: MenuBarStyle, desk: DeskPicture, needsTheUser: Bool, favorites: [String], groupsByMonitor: Bool) {
        self.style = style
        self.desk = desk.with(favorites: favorites).with(style.facts)
        self.needsTheUser = needsTheUser
        self.favorites = favorites
        self.groupsByMonitor = groupsByMonitor
    }

    var workspaces: [WorkspacePicture] { desk.workspaces }
    var focusedWorkspace: WorkspacePicture? { desk.focusedWorkspace }

    /// The workspaces that the strips (pills, dots, …) show: the favorite ones in the order of the user, also when
    /// they are empty, then the other ones that the monitors show. The favorites stay where they are, under the mouse.
    /// Without favorites, all workspaces with windows, in the order of the workspaces. Grouped by monitor, if asked for
    var strip: [WorkspacePicture] {
        let strip: [WorkspacePicture]
        if favorites.isEmpty {
            strip = workspaces.filter(\.isListed)
        } else {
            let byName = Dictionary(workspaces.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            let favoriteNames = Set(favorites)
            strip = favorites.compactMap { byName[$0] } + workspaces.filter { $0.isVisible && !favoriteNames.contains($0.name) }
        }
        guard groupsByMonitor else { return strip }
        return strip.enumerated().sorted { ($0.element.monitorIndex, $0.offset) < ($1.element.monitorIndex, $1.offset) }.map(\.element)
    }

    func isInStrip(_ workspace: WorkspacePicture) -> Bool {
        favorites.isEmpty ? workspace.isListed : workspace.isVisible || favorites.contains(workspace.name)
    }

    /// A change of the focused workspace, of the shown or listed workspaces, of the binding mode or of the style is
    /// animated. Not a new app icon, another window in front or a window that moved: the item just shows it. Compared at the end of every refresh session, without
    /// allocations
    func looksAnimatedTheSame(as other: MenuBarState) -> Bool {
        style == other.style && desk.text == other.desk.text && favorites == other.favorites &&
            groupsByMonitor == other.groupsByMonitor &&
            workspaces.elementsEqual(other.workspaces) {
                $0.name == $1.name && $0.isFocused == $1.isFocused && $0.isVisible == $1.isVisible &&
                    $0.isEffectivelyEmpty == $1.isEffectivelyEmpty &&
                    style.windowCountBucket($0.windows.count) == style.windowCountBucket($1.windows.count) &&
                    $0.monitorIndex == $1.monitorIndex
            }
    }
}

extension DeskPicture {
    /// An empty workspace is kept only if it's persistent: a favorite one is in the strips of the menu bar item anyway
    fileprivate func with(favorites: [String]) -> DeskPicture {
        var names = Set(workspaces.map(\.name))
        let missing = favorites.filter { names.insert($0).inserted } // A favorite that is listed twice is added once
        if missing.isEmpty { return self }
        var result = self
        // The segments of each name once, not for every comparison
        result.workspaces = (workspaces + missing.map { WorkspacePicture(name: $0, isEffectivelyEmpty: true) })
            .map { ($0.name.toLogicalSegments(), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        return result
    }

    /// Without the other facts of the windows, which only the focused workspace has
    fileprivate func with(_ facts: Set<MenuBarStyle.WindowFact>) -> DeskPicture {
        guard let focused = workspaces.firstIndex(where: \.isFocused) else { return self }
        var result = self
        if !facts.contains(.order) { result.workspaces[focused].frontToBack = [] }
        if !facts.contains(.places) { result.workspaces[focused].places = nil }
        return result
    }
}

/// The menu bar item on its way from one state to the next
struct MenuBarTransition: Equatable {
    let from: MenuBarState
    /// From 0 to 1, linear in time
    var progress: Double
    /// Reduce Motion (accessibility): the old state fades into the new one, nothing moves
    let reduceMotion: Bool
}

/// Animates the menu bar item when the focused workspace (or the style, or the binding mode) changes. Nothing runs
/// between changes: no timer, and the item is drawn once per change. During a change, the item is drawn once per frame,
/// for ``duration``
@MainActor
final class MenuBarAnimator: ObservableObject {
    static let shared = MenuBarAnimator()

    private init() {}

    /// nil while nothing moves
    @Published private(set) var transition: MenuBarTransition? = nil
    private var animation: Task<Void, Never>? = nil
    private var last: MenuBarState? = nil

    private static let duration: Duration = .milliseconds(320)
    private static let frameInterval: Duration = .milliseconds(16)

    /// The item shows the state from now on, whatever changed it: the first one as it is, the next ones with a transition from the
    /// one before
    func follow(_ state: MenuBarState) {
        defer { last = state }
        guard let before = last, !before.looksAnimatedTheSame(as: state) else { return }
        // A change during a change starts from where the previous one was going: the old state is the state it was going
        // to, not what was on the screen
        animation?.cancel()
        transition = MenuBarTransition(
            from: before,
            progress: 0,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
        )
        let start = ContinuousClock.now
        animation = Task.startUnstructured {
            while true {
                try? await Task.sleep(for: Self.frameInterval)
                if Task.isCancelled { return }
                let progress = (ContinuousClock.now - start) / Self.duration
                if progress >= 1 {
                    self.transition = nil
                    return
                }
                self.transition?.progress = progress
            }
        }
    }
}

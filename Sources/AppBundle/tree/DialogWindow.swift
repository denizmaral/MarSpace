import AppKit
import Common

// Which window a dialog belongs to. The accessibility API doesn't tell: the parent of a dialog is its app. What tells is
// the main window of the app (an alert, a utility panel or the settings of Xcode leave the main window what it was), and
// for a modal dialog that is the main window itself (an open panel) the window that had the focus before.
//
// A dialog opens on the workspace of its window (the app may show it while the user is on another workspace), and the two
// stay together when one of them is moved to another workspace (see ``Window/takeAlong(from:)``)

/// What a new dialog tells about the window that it belongs to. Asked on the thread of the app
struct DialogFacts: Sendable, Equatable {
    let isModal: Bool
    /// The main window of the app: a native window id. The dialog can be the main window itself
    let mainWindow: UInt32?
}

/// What MarSpace asks a new window for, in one job of its app
struct NewWindowFacts: Sendable {
    let type: AxUiElementWindowType
    /// Only of a dialog: the other windows aren't asked
    let dialog: DialogFacts?
    /// How long `dialog` took
    let dialogDuration: Duration
}

extension AxUiElementMock {
    func newWindowFacts(
        axApp: AxUiElementMock,
        _ id: KnownBundleId?,
        _ activationPolicy: NSApplication.ActivationPolicy,
        _ windowLevel: MacOsWindowLevel?,
    ) -> NewWindowFacts {
        let type = getWindowType(axApp: axApp, id, activationPolicy, windowLevel)
        guard type == .dialog else { return NewWindowFacts(type: type, dialog: nil, dialogDuration: .zero) }
        let start = ContinuousClock.now
        let dialog = DialogFacts(isModal: get(Ax.modalAttr) == true, mainWindow: axApp.get(Ax.mainWindowAttr)?.windowId)
        return NewWindowFacts(type: type, dialog: dialog, dialogDuration: ContinuousClock.now - start)
    }
}

extension DialogFacts {
    /// - Parameter opaqueId: the id that MarSpace has for a native window id, also for a window that isn't registered yet
    /// - Parameter lastFocused: the window that had the focus in the app before the dialog
    func link(of dialog: OpaqueWindowId, lastFocused: OpaqueWindowId?, opaqueId: (UInt32) -> OpaqueWindowId) -> DialogLink? {
        DialogLink(of: dialog, isModal: isModal, mainWindow: mainWindow.map(opaqueId), lastFocused: lastFocused)
    }
}

/// How a dialog was opened. It doesn't change while the dialog lives
struct DialogLink: Equatable {
    /// An id, not the window: at the start of MarSpace a dialog can be registered before its window
    let window: OpaqueWindowId
    /// Its app can't be used until the dialog closes
    let openedModal: Bool

    /// - Parameter lastFocused: the window that had the focus in the app before the dialog
    /// - Returns: nil: the dialog stands alone, or nothing tells its window. A window that an app opens over another one
    ///   without a modal state is like one that stands alone (Calculator): both are the main window and not modal
    init?(of dialog: OpaqueWindowId, isModal: Bool, mainWindow: OpaqueWindowId?, lastFocused: OpaqueWindowId?) {
        if let mainWindow, mainWindow != dialog {
            window = mainWindow
        } else if isModal, let lastFocused, lastFocused != dialog {
            window = lastFocused
        } else {
            return nil
        }
        openedModal = isModal
    }
}

/// Where a new window goes. A dialog goes to its window: the user may be on another workspace when the app opens it
@MainActor
func workspaceOfNewWindow(previous: String?, link: DialogLink?, otherwise: @MainActor () -> Workspace) -> Workspace {
    previous.map { Workspace.get(byName: $0) } ?? link?.livingWindow?.nodeWorkspace ?? otherwise()
}

extension DialogLink {
    /// nil: the window isn't registered yet, it's closed, or it's on no workspace (minimized)
    @MainActor
    fileprivate var livingWindow: Window? {
        Window.get(byId: window).flatMap { $0.lifeStatus.isInhabited && $0.nodeWorkspace != nil ? $0 : nil }
    }
}

extension Window {
    /// The windows that the dialog belongs to: its window, the window of that one if it's a dialog too, and so on. Empty
    /// for a window that belongs to none
    @MainActor
    private var dialogChain: [Window] {
        var chain: [Window] = []
        var visited: Set = [windowId] // The apps tell the links: a circle must not hang MarSpace
        var link = dialogLink
        while let window = link?.livingWindow, visited.insert(window.windowId).inserted {
            chain.append(window)
            link = window.dialogLink
        }
        return chain
    }

    /// The window that the dialog belongs to. nil: it's not a dialog, it stands alone, or its window is gone
    @MainActor
    var dialogWindow: Window? { dialogChain.last }

    /// The window was moved from the workspace `source` to another one: what belongs to it goes along. These are its dialogs.
    /// A modal dialog takes its window along too: it has the focus as long as it's open, so it's what a shortcut moves, and
    /// the window can't be used without it. Any other dialog goes alone
    @MainActor
    func takeAlong(from source: Workspace?) {
        guard let source, let target = nodeWorkspace, source !== target else { return }
        var top: Window = self
        for window in dialogChain {
            guard top.dialogLink?.openedModal == true, window.nodeWorkspace === source else { break }
            top = window
        }
        let companions = source.allLeafWindowsRecursive.filter { $0 !== self && ($0 === top || $0.dialogChain.contains(top)) }
        for window in companions { window.goAlong(to: target) }
        if !companions.isEmpty { markAsMostRecentChild() }
    }

    @MainActor
    private func goAlong(to target: Workspace) {
        switch windowParentCases {
            case .tilingContainer: bindAsNewTilingWindow(to: target)
            case .floatingWindowsContainer: bindAsFloatingWindow(to: target)
            case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer,
                 .macosPopupWindowsContainer, nil: break // macOS has it somewhere else than on the workspace
        }
    }

    /// The window was registered and has its place. The windows of an app are registered in any order: a dialog whose window
    /// isn't there yet opens like a window that stands alone, and comes to its window when that one is registered. Not if
    /// the user moved it meanwhile
    /// - Parameter isPlaceKnown: the window is where it was in the previous run of MarSpace
    @MainActor
    func registerDialogLink(_ link: DialogLink?, isPlaceKnown: Bool) {
        dialogLink = link
        if let link, !isPlaceKnown, link.livingWindow == nil { openedWithoutItsWindowOn = nodeWorkspace }
        guard lifeStatus.isInhabited, let workspace = nodeWorkspace else { return }
        for dialog in Workspace.all.flatMap(\.allLeafWindowsRecursive) where dialog.dialogLink?.window == windowId {
            guard let source = dialog.openedWithoutItsWindowOn else { continue }
            dialog.openedWithoutItsWindowOn = nil
            guard dialog.nodeWorkspace === source, source !== workspace else { continue }
            dialog.goAlong(to: workspace)
            dialog.takeAlong(from: source)
        }
    }
}

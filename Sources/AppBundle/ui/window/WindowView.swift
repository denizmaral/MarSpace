import SwiftUI

/// The window: the map, over it what the bar leads to, over all of it the bar
struct WindowView: View {
    @Environment(WindowModel.self) private var model

    var body: some View {
        let picture = Desk.shared.picture
        let close = model.closeTo(picture)
        let showsMap = model.place == .workspaces || model.place == .look
        GeometryReader { proxy in
            let geometry = WindowGeometry(size: proxy.size)
            let screen = close.flatMap { picture.monitors.getOrNil(atIndex: $0.monitorIndex) }.flatMap(geometry.closeUp(of:))
            ZStack(alignment: .topLeading) {
                Rectangle().fill(.ground)
                WorkspaceMap(
                    picture: picture, size: proxy.size, area: geometry.map,
                    closeUp: close.flatMap { close in screen.map { .init(workspace: close.name, place: $0) } },
                    border: model.store.settings.appearance.focusBorder,
                    ringed: model.place == .look ? close : picture.focusedWorkspace,
                ) { model.comeCloser(to: $0.name) }
                    .animation(Motion.surface.allowed, value: picture) // What happens on the desk moves here too
                    .opacity(showsMap ? 1 : 0)
                    .scaleEffect(showsMap ? 1 : 0.94)
                    .allowsHitTesting(showsMap)
                    .accessibilityHidden(!showsMap)
                if let close, let screen {
                    Group {
                        if model.place == .look {
                            VStack(alignment: .leading, spacing: 24) { SettingSections(of: .look) }
                        } else {
                            WorkspaceColumn(workspace: close, monitors: picture.monitors).id(close.name)
                        }
                    }
                    .scrollsAsColumn(bottom: WindowGeometry.margin)
                    .frame(height: proxy.size.height - screen.minY)
                    .id(model.place)
                    .offset(x: screen.maxX + WindowGeometry.margin, y: screen.minY)
                    .transition(Self.beside)
                }
                if model.place == .shortcuts {
                    ShortcutsPlace(size: proxy.size, picture: picture, model: model.keyboard).transition(Self.page)
                }
                if model.place == .rules { RulesPlace(size: proxy.size, model: model.rules).transition(Self.page) }
                if model.place == .behavior { BehaviorPlace(size: proxy.size).transition(Self.page) }
                WindowBar(isOpen: model.isClose(picture)).frame(width: proxy.size.width)
                if let search = model.search {
                    Rectangle().fill(.shade).contentShape(.rect).onTapGesture(perform: model.toggleSearch).accessibilityHidden(true).transition(.opacity)
                    SearchView(model: search, prompt: "Windows, workspaces, shortcuts, settings")
                        .onExitCommand(perform: model.toggleSearch)
                        .padding(.top, proxy.size.height / 6)
                        .frame(width: proxy.size.width)
                        .transition(OpacityTransition().combined(with: ScaleTransition(0.97)))
                }
                if let removal = model.store.removal {
                    UndoNote(message: removal.message, undo: model.store.undoRemoval)
                        .frame(width: proxy.size.width, height: proxy.size.height - WindowGeometry.margin / 2, alignment: .bottom)
                        .transition(OpacityTransition().combined(with: OffsetTransition(CGSize(width: 0, height: 24))))
                }
            }
            .animation(Motion.surface.allowed, value: model.store.removal)
        }
        .ignoresSafeArea()
        .onChange(of: model.store.settings.appearance.gaps, initial: true) { model.showGaps() }
        .environment(model.store)
        .tint(Color(nsColor: .controlAccentColor))
    }

    /// A page comes a little closer, and is gone before the map is back
    private static var page: some Transition {
        AsymmetricTransition(
            insertion: OpacityTransition().combined(with: ScaleTransition(1.03)).animation(Motion.surface.allowed),
            removal: OpacityTransition().animation(Motion.leave.allowed),
        )
    }

    /// What stands beside a workspace comes in once the camera is nearly there
    static var beside: some Transition {
        AsymmetricTransition(
            insertion: OpacityTransition().combined(with: OffsetTransition(CGSize(width: 36, height: 0))).animation(Motion.surface.allowed?.delay(0.2)),
            removal: OpacityTransition().animation(Motion.leave.allowed),
        )
    }
}
